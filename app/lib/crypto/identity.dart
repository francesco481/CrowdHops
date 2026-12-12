import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'bytes.dart';

/// What a user shares with friends (via QR): enough to encrypt to them and
/// to verify their signatures. Never contains private material.
class PublicIdentity {
  /// X25519 public key (32 B), used for message encryption.
  final Uint8List dhPublicKey;

  /// Ed25519 public key (32 B), used for SOS / alert signatures.
  final Uint8List signPublicKey;

  /// `SHA-256(signPublicKey)[0..<4]`, the spec's `senderKeyId`.
  final Uint8List keyId;

  PublicIdentity._(this.dhPublicKey, this.signPublicKey, this.keyId);

  static Future<PublicIdentity> fromKeys({
    required List<int> dhPublicKey,
    required List<int> signPublicKey,
  }) async {
    if (dhPublicKey.length != 32 || signPublicKey.length != 32) {
      throw ArgumentError('Public keys must be 32 bytes each.');
    }
    return PublicIdentity._(
      Uint8List.fromList(dhPublicKey),
      Uint8List.fromList(signPublicKey),
      await computeKeyId(signPublicKey),
    );
  }

  String get keyIdHex => toHex(keyId);
}

Future<Uint8List> computeKeyId(List<int> signPublicKey) async {
  final hash = await Sha256().hash(signPublicKey);
  return Uint8List.fromList(hash.bytes.sublist(0, 4));
}

/// This device's long-term keys. Generated once on first launch; persist
/// [exportSeeds] in secure storage and restore with [importSeeds].
class Identity {
  final SimpleKeyPair dhKeyPair;
  final SimpleKeyPair signKeyPair;
  final PublicIdentity publicIdentity;
  final Uint8List _dhSeed;
  final Uint8List _signSeed;

  Identity._(
    this.dhKeyPair,
    this.signKeyPair,
    this.publicIdentity,
    this._dhSeed,
    this._signSeed,
  );

  static Future<Identity> generate() =>
      fromSeeds(dhSeed: randomBytes(32), signSeed: randomBytes(32));

  static Future<Identity> fromSeeds({
    required List<int> dhSeed,
    required List<int> signSeed,
  }) async {
    if (dhSeed.length != 32 || signSeed.length != 32) {
      throw ArgumentError('Seeds must be 32 bytes each.');
    }
    final dh = await X25519().newKeyPairFromSeed(dhSeed);
    final sign = await Ed25519().newKeyPairFromSeed(signSeed);
    final pub = await PublicIdentity.fromKeys(
      dhPublicKey: (await dh.extractPublicKey()).bytes,
      signPublicKey: (await sign.extractPublicKey()).bytes,
    );
    return Identity._(
      dh,
      sign,
      pub,
      Uint8List.fromList(dhSeed),
      Uint8List.fromList(signSeed),
    );
  }

  /// 64 secret bytes: X25519 seed || Ed25519 seed.
  Uint8List exportSeeds() => concatBytes([_dhSeed, _signSeed]);

  static Future<Identity> importSeeds(List<int> seeds) {
    if (seeds.length != 64) {
      throw ArgumentError('Expected 64 seed bytes, got ${seeds.length}.');
    }
    return fromSeeds(
      dhSeed: seeds.sublist(0, 32),
      signSeed: seeds.sublist(32, 64),
    );
  }
}
