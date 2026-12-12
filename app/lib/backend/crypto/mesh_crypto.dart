import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import '../protocol/wire_codec.dart';

/// The festival organizer's Ed25519 PUBLIC key, pinned in the app: official
/// alerts must verify against it. The private seed is NOT in this repository
/// (only the organizer holds it); regenerate the pair with
/// `dart run tool/organizer_keygen.dart` and update this constant.
const String kOrganizerPublicKeyHex =
    'd2e5c3c35f68479e2f9c2a18737c13e062ca35576a48ec7cd8803db34df02c53';

/// Cryptographic identity, QR key exchange, Squad AEAD (AES-256-GCM + HKDF),
/// and Ed25519 signature verification matching `docs/protocol/app-packets.md`.
class MeshCrypto {
  final Ed25519 _ed25519 = Ed25519();
  final AesGcm _aesGcm = AesGcm.with256bits();
  final Hkdf _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
  final Hmac _hmacSha256 = Hmac.sha256();
  final Sha256 _sha256 = Sha256();
  final math.Random _rng = math.Random.secure();

  Uint8List randomBytes(int length) {
    final out = Uint8List(length);
    for (var i = 0; i < length; i++) {
      out[i] = _rng.nextInt(256);
    }
    return out;
  }

  Future<SimpleKeyPair> keyPairFromSeed(Uint8List seed32) {
    return _ed25519.newKeyPairFromSeed(seed32);
  }

  Future<Uint8List> publicKeyBytes(SimpleKeyPair keyPair) async {
    final pub = await keyPair.extractPublicKey();
    return Uint8List.fromList(pub.bytes);
  }

  /// First 4 bytes of SHA-256(senderSigningPubKey).
  Future<Uint8List> computeSenderKeyId(Uint8List publicKeyBytes) async {
    final hash = await _sha256.hash(publicKeyBytes);
    return Uint8List.fromList(hash.bytes.sublist(0, 4));
  }

  /// Rotating 4-byte ephemeral node ID:
  /// `HMAC-SHA256(identitySeed, "ch-ephem" || uint64_be(unixSec / 900))[0..<4]`.
  Future<Uint8List> computeEphemeralNodeId(
    Uint8List identitySeed,
    int unixSec,
  ) async {
    final window = unixSec ~/ 900;
    final msg = Uint8List(8 + 8);
    msg.setRange(0, 8, utf8.encode('ch-ephem'));
    final bd = ByteData.sublistView(msg);
    bd.setUint32(8, (window >> 32) & 0xFFFFFFFF, Endian.big);
    bd.setUint32(12, window & 0xFFFFFFFF, Endian.big);
    final mac = await _hmacSha256.calculateMac(msg, secretKey: SecretKey(identitySeed));
    return Uint8List.fromList(mac.bytes.sublist(0, 4));
  }

  /// `HMAC-SHA256(squadKey, ephemeralNodeId)[0..<6]`.
  Future<Uint8List> computeSquadTag(
    Uint8List squadRootKey,
    Uint8List ephemeralNodeId,
  ) async {
    final mac = await _hmacSha256.calculateMac(
      ephemeralNodeId,
      secretKey: SecretKey(squadRootKey),
    );
    return Uint8List.fromList(mac.bytes.sublist(0, 6));
  }

  /// `squadEncKey = HKDF-SHA256(ikm: squadRootKey, info: "crowdhops-squad-v1")` (32B).
  Future<SecretKey> deriveSquadEncKey(Uint8List squadRootKey) {
    return _hkdf.deriveKey(
      secretKey: SecretKey(squadRootKey),
      nonce: const <int>[],
      info: utf8.encode('crowdhops-squad-v1'),
    );
  }

  /// Layout: `nonce (12 B) || ciphertext (M B) || gcmTag (16 B)`.
  Future<Uint8List> encryptSquadPayload({
    required Uint8List squadRootKey,
    required Uint8List plaintext,
    required Uint8List aad,
    // Fixed nonce for test vectors only: AES-GCM must never reuse a nonce
    // with the same key.
    @visibleForTesting Uint8List? nonce,
  }) async {
    final encKey = await deriveSquadEncKey(squadRootKey);
    nonce ??= randomBytes(12);
    final box = await _aesGcm.encrypt(
      plaintext,
      secretKey: encKey,
      nonce: nonce,
      aad: aad,
    );
    final out = Uint8List(12 + box.cipherText.length + 16);
    out.setRange(0, 12, nonce);
    out.setRange(12, 12 + box.cipherText.length, box.cipherText);
    out.setRange(12 + box.cipherText.length, out.length, box.mac.bytes);
    return out;
  }

  Future<Uint8List?> decryptSquadPayload({
    required Uint8List squadRootKey,
    required Uint8List payload,
    required Uint8List aad,
  }) async {
    if (payload.length < 28) return null;
    try {
      final encKey = await deriveSquadEncKey(squadRootKey);
      final nonce = payload.sublist(0, 12);
      final cipherText = payload.sublist(12, payload.length - 16);
      final mac = Mac(payload.sublist(payload.length - 16));
      final plain = await _aesGcm.decrypt(
        SecretBox(cipherText, nonce: nonce, mac: mac),
        secretKey: encKey,
        aad: aad,
      );
      return Uint8List.fromList(plain);
    } catch (_) {
      return null;
    }
  }

  Future<WireMeshPacket> signPacket(
    WireMeshPacket unsignedPacket,
    SimpleKeyPair keyPair,
  ) async {
    final preimage = unsignedPacket.signaturePreimage();
    final sig = await _ed25519.sign(preimage, keyPair: keyPair);
    return unsignedPacket.withSignature(Uint8List.fromList(sig.bytes));
  }

  Future<bool> verifyPacketSignature(
    WireMeshPacket packet,
    Uint8List signerPublicKeyBytes,
  ) async {
    final sigBytes = packet.signature;
    if (sigBytes == null || sigBytes.length != kEd25519SignatureBytes) {
      return false;
    }
    try {
      final pubKey = SimplePublicKey(signerPublicKeyBytes, type: KeyPairType.ed25519);
      return await _ed25519.verify(
        packet.signaturePreimage(),
        signature: Signature(sigBytes, publicKey: pubKey),
      );
    } catch (_) {
      return false;
    }
  }
}
