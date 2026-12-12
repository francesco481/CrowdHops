import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../domain/models.dart';
import 'bytes.dart';
import 'identity.dart';
import 'mesh_packet.dart';

/// A group's shared key, from the join QR code. Every member can decrypt.
class SquadKey {
  /// `HMAC-SHA256(rootKey, "group")[0..<16]` in hex (the `groupTag`).
  /// Local lookup only; never put on air.
  final String groupTag;
  final SecretKey encKey;

  /// The 32 secret bytes shared through the join QR code. Persist these.
  final Uint8List rootKey;

  SquadKey._(this.groupTag, this.encKey, this.rootKey);

  static Future<SquadKey> fromRootKey(List<int> rootKey) async {
    if (rootKey.length != 32) {
      throw ArgumentError('Squad root key must be 32 bytes.');
    }
    final root = SecretKey(rootKey);
    final encKey = await Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
      secretKey: root,
      nonce: const <int>[],
      info: utf8.encode('crowdhops-squad-v1'),
    );
    final tag = await Hmac.sha256()
        .calculateMac(utf8.encode('group'), secretKey: root);
    return SquadKey._(
      toHex(tag.bytes.sublist(0, 16)),
      encKey,
      Uint8List.fromList(rootKey),
    );
  }

  static Future<SquadKey> generate() => fromRootKey(randomBytes(32));
}

class OpenedSquadMessage {
  final SquadKey squad;
  final Uint8List senderKeyId;
  final Uint8List plaintext;

  const OpenedSquadMessage({
    required this.squad,
    required this.senderKeyId,
    required this.plaintext,
  });

  String get text => utf8.decode(plaintext, allowMalformed: true);
}

/// Squad AEAD from docs/protocol/app-packets.md §4:
/// payload = `nonce (12) || ciphertext || gcmTag (16)`, AAD = immutable header.
class SquadCipher {
  static const int nonceLength = 12;
  static const int macLength = 16;
  static const int overhead = nonceLength + macLength; // 28
  static const int maxPlaintext = MeshPacket.maxPayload - overhead; // 127

  static final _aes = AesGcm.with256bits();

  static Future<MeshPacket> seal({
    required SquadKey squad,
    required Identity sender,
    required List<int> plaintext,
    PacketType type = PacketType.squadChat,
    QoSPriority priority = QoSPriority.normalP2,
    int ttl = 8,
    GeoDelta4 geoHint = MeshPacket.unknownGeo,
    DateTime? now,
    Uint8List? msgId,
  }) async {
    if (type != PacketType.squadChat && type != PacketType.squadLocation) {
      throw ArgumentError.value(type, 'type', 'must be a squad packet type');
    }
    if (plaintext.length > maxPlaintext) {
      throw ArgumentError.value(
          plaintext.length, 'plaintext', 'at most $maxPlaintext bytes');
    }
    final draft = MeshPacket(
      type: type,
      priority: priority,
      ttl: ttl,
      msgId: msgId ?? randomBytes(8),
      senderKeyId: sender.publicIdentity.keyId,
      timestampSec: (now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000,
      geoHint: geoHint,
      payload: Uint8List(0),
    );
    final nonce = randomBytes(nonceLength);
    final box = await _aes.encrypt(
      plaintext,
      secretKey: squad.encKey,
      nonce: nonce,
      aad: draft.immutableHeader(),
    );
    return draft.copyWith(
      payload: concatBytes([nonce, box.cipherText, box.mac.bytes]),
    );
  }

  /// Tries each squad the user belongs to; `null` if none can open it.
  static Future<OpenedSquadMessage?> open(
    MeshPacket packet,
    Iterable<SquadKey> squads,
  ) async {
    if (packet.type != PacketType.squadChat &&
        packet.type != PacketType.squadLocation) {
      return null;
    }
    final p = packet.payload;
    if (p.length < overhead) return null;
    final box = SecretBox(
      p.sublist(nonceLength, p.length - macLength),
      nonce: p.sublist(0, nonceLength),
      mac: Mac(p.sublist(p.length - macLength)),
    );
    final aad = packet.immutableHeader();
    for (final squad in squads) {
      try {
        final clear =
            await _aes.decrypt(box, secretKey: squad.encKey, aad: aad);
        return OpenedSquadMessage(
          squad: squad,
          senderKeyId: packet.senderKeyId,
          plaintext: Uint8List.fromList(clear),
        );
      } on SecretBoxAuthenticationError {
        continue;
      }
    }
    return null;
  }
}
