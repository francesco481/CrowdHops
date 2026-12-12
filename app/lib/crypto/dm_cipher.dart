import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../domain/models.dart';
import 'bytes.dart';
import 'identity.dart';
import 'mesh_packet.dart';

class OpenedDirectMessage {
  final PublicIdentity sender;
  final Uint8List plaintext;

  const OpenedDirectMessage({required this.sender, required this.plaintext});

  String get text => utf8.decode(plaintext, allowMalformed: true);
}

/// End-to-end encryption for one-to-one messages that hop through strangers.
///
/// Payload of a `directMessage` packet:
///   `recipientTag (4) || ephemeralPub (32) || ciphertext || gcmTag (16)`
///
/// * `recipientTag = HMAC-SHA256(pairKey, msgId)[0..<4]`, where `pairKey`
///   comes from ECDH(sender static, recipient static). Only the two friends
///   can compute it, so relays cannot tell who the message is for, and the
///   recipient finds its messages without trying a decryption per packet.
/// * `key || nonce = HKDF-SHA256(ECDH(eph, R) || ECDH(S, R),
///   salt = ephPub || S_pub || R_pub, info = "crowdhops-dm-v1")`.
///   The fresh ephemeral key gives each message its own key (so the nonce
///   can be derived, saving 12 bytes on air); mixing in the sender's static
///   key authenticates the sender without a 64-byte signature.
/// * AES-256-GCM with AAD = immutable header || recipientTag || ephPub, so
///   relays may change `ttl` / `hopCount` but nothing else.
/// * The header's `senderKeyId` is `SHA-256(ephPub)[0..<4]`: it changes per
///   message and does not reveal the sender to relays.
class DmCipher {
  DmCipher(this.me);

  final Identity me;

  static const int tagLength = 4;
  static const int ephLength = 32;
  static const int macLength = 16;
  static const int overhead = tagLength + ephLength + macLength; // 52
  static const int maxPlaintext = MeshPacket.maxPayload - overhead; // 103

  static final _x25519 = X25519();
  static final _aes = AesGcm.with256bits();
  static final _hmac = Hmac.sha256();
  static final List<int> _dmInfo = utf8.encode('crowdhops-dm-v1');
  static final List<int> _pairInfo = utf8.encode('crowdhops-dm-tag-v1');

  final Map<String, SecretKey> _pairKeys = {};

  Future<MeshPacket> seal({
    required PublicIdentity recipient,
    required List<int> plaintext,
    QoSPriority priority = QoSPriority.normalP2,
    int ttl = 8,
    GeoDelta4 geoHint = MeshPacket.unknownGeo,
    DateTime? now,
    Uint8List? msgId,
    // Fixed ephemeral key for test vectors only. Never reuse in production:
    // a repeated ephemeral key repeats the message key and nonce.
    @visibleForTesting List<int>? ephemeralSeed,
  }) async {
    if (plaintext.length > maxPlaintext) {
      throw ArgumentError.value(
          plaintext.length, 'plaintext', 'at most $maxPlaintext bytes');
    }
    final id = msgId ?? randomBytes(8);
    final eph = ephemeralSeed == null
        ? await _x25519.newKeyPair()
        : await _x25519.newKeyPairFromSeed(ephemeralSeed);
    final ephPub = Uint8List.fromList((await eph.extractPublicKey()).bytes);

    final (key, nonce) = await _messageKey(
      ss1: await _dh(eph, recipient.dhPublicKey),
      ss2: await _dh(me.dhKeyPair, recipient.dhPublicKey),
      ephPub: ephPub,
      senderPub: me.publicIdentity.dhPublicKey,
      recipientPub: recipient.dhPublicKey,
    );
    final tag = await recipientTag(recipient, id);
    final ephKeyId = (await Sha256().hash(ephPub)).bytes.sublist(0, 4);

    final draft = MeshPacket(
      type: PacketType.directMessage,
      priority: priority,
      ttl: ttl,
      msgId: id,
      senderKeyId: Uint8List.fromList(ephKeyId),
      timestampSec: (now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000,
      geoHint: geoHint,
      payload: Uint8List(0),
    );
    final box = await _aes.encrypt(
      plaintext,
      secretKey: key,
      nonce: nonce,
      aad: concatBytes([draft.immutableHeader(), tag, ephPub]),
    );
    return draft.copyWith(
      payload: concatBytes([tag, ephPub, box.cipherText, box.mac.bytes]),
    );
  }

  /// Returns the message if it is addressed to [me] and was sent by one of
  /// [contacts]; otherwise `null` (the caller should relay it on).
  Future<OpenedDirectMessage?> open(
    MeshPacket packet,
    Iterable<PublicIdentity> contacts,
  ) async {
    if (packet.type != PacketType.directMessage) return null;
    final p = packet.payload;
    if (p.length < overhead) return null;

    final tag = p.sublist(0, tagLength);
    final ephPub = p.sublist(tagLength, tagLength + ephLength);
    final cipherText = p.sublist(tagLength + ephLength, p.length - macLength);
    final mac = p.sublist(p.length - macLength);
    final aad = concatBytes([packet.immutableHeader(), tag, ephPub]);

    for (final sender in contacts) {
      final expected = await recipientTag(sender, packet.msgId);
      if (!constantTimeEquals(tag, expected)) continue;
      try {
        final (key, nonce) = await _messageKey(
          ss1: await _dh(me.dhKeyPair, ephPub),
          ss2: await _dh(me.dhKeyPair, sender.dhPublicKey),
          ephPub: ephPub,
          senderPub: sender.dhPublicKey,
          recipientPub: me.publicIdentity.dhPublicKey,
        );
        final clear = await _aes.decrypt(
          SecretBox(cipherText, nonce: nonce, mac: Mac(mac)),
          secretKey: key,
          aad: aad,
        );
        return OpenedDirectMessage(
          sender: sender,
          plaintext: Uint8List.fromList(clear),
        );
      } on SecretBoxAuthenticationError {
        continue; // tampered, or a tag collision with another contact
      } on ArgumentError {
        continue; // invalid ephemeral key
      }
    }
    return null;
  }

  /// The 4-byte tag that marks a packet between [me] and [peer].
  Future<Uint8List> recipientTag(PublicIdentity peer, List<int> msgId) async {
    final mac =
        await _hmac.calculateMac(msgId, secretKey: await _pairKey(peer));
    return Uint8List.fromList(mac.bytes.sublist(0, tagLength));
  }

  Future<SecretKey> _pairKey(PublicIdentity peer) async {
    final cacheKey = toHex(peer.dhPublicKey);
    final cached = _pairKeys[cacheKey];
    if (cached != null) return cached;
    final shared = await _dh(me.dhKeyPair, peer.dhPublicKey);
    final key = await Hkdf(hmac: _hmac, outputLength: 32).deriveKey(
      secretKey: SecretKey(shared),
      nonce: const <int>[],
      info: _pairInfo,
    );
    _pairKeys[cacheKey] = key;
    return key;
  }

  static Future<Uint8List> _dh(SimpleKeyPair keyPair, List<int> remote) async {
    final secret = await _x25519.sharedSecretKey(
      keyPair: keyPair,
      remotePublicKey: SimplePublicKey(remote, type: KeyPairType.x25519),
    );
    final bytes = Uint8List.fromList(await secret.extractBytes());
    if (isAllZero(bytes)) {
      throw ArgumentError('Low-order X25519 public key');
    }
    return bytes;
  }

  static Future<(SecretKey, List<int>)> _messageKey({
    required List<int> ss1,
    required List<int> ss2,
    required List<int> ephPub,
    required List<int> senderPub,
    required List<int> recipientPub,
  }) async {
    final okm = await Hkdf(hmac: _hmac, outputLength: 44).deriveKey(
      secretKey: SecretKey(concatBytes([ss1, ss2])),
      nonce: concatBytes([ephPub, senderPub, recipientPub]),
      info: _dmInfo,
    );
    final bytes = await okm.extractBytes();
    return (SecretKey(bytes.sublist(0, 32)), bytes.sublist(32, 44));
  }
}
