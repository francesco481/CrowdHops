import 'dart:typed_data';

import '../domain/models.dart';
import 'bytes.dart';

/// Binary `MeshPacket` from docs/protocol/app-packets.md §4 (big-endian, max 180 bytes).
///
/// | 0 version | 1 type<<4 \| priority | 2 ttl | 3 hopCount | 4..12 msgId |
/// | 12..16 senderKeyId | 16..20 timestampSec | 20..24 geoHint | 24 payloadLen |
/// | 25.. payload | optional 64 B Ed25519 signature |
class MeshPacket {
  static const int version1 = 1;
  static const int headerLength = 25;
  static const int maxLength = 180;
  static const int signatureLength = 64;
  static const int maxPayload = maxLength - headerLength; // 155
  static const int maxSignedPayload = maxPayload - signatureLength; // 91
  static const int maxTtl = 15;
  static const GeoDelta4 unknownGeo = GeoDelta4(dx: -32768, dy: -32768);

  final int version;
  final PacketType type;
  final QoSPriority priority;
  final int ttl;
  final int hopCount;
  final Uint8List msgId;
  final Uint8List senderKeyId;
  final int timestampSec;
  final GeoDelta4 geoHint;
  final Uint8List payload;
  final Uint8List? signature;

  MeshPacket({
    this.version = version1,
    required this.type,
    required this.priority,
    required this.ttl,
    this.hopCount = 0,
    required this.msgId,
    required this.senderKeyId,
    required this.timestampSec,
    this.geoHint = unknownGeo,
    required this.payload,
    this.signature,
  }) {
    _check(version >= 0 && version <= 255, 'version');
    _check(ttl >= 0 && ttl <= maxTtl, 'ttl must be 0..$maxTtl');
    _check(hopCount >= 0 && hopCount <= 15, 'hopCount must be 0..15');
    _check(msgId.length == 8, 'msgId must be 8 bytes');
    _check(senderKeyId.length == 4, 'senderKeyId must be 4 bytes');
    _check(timestampSec >= 0 && timestampSec <= 0xFFFFFFFF, 'timestampSec');
    _check(_isInt16(geoHint.dx) && _isInt16(geoHint.dy), 'geoHint');
    _check(signature == null || signature!.length == signatureLength,
        'signature must be $signatureLength bytes');
    final limit = signature == null ? maxPayload : maxSignedPayload;
    _check(payload.length <= limit, 'payload exceeds $limit bytes');
  }

  static bool _isInt16(int v) => v >= -32768 && v <= 32767;

  static void _check(bool ok, String message) {
    if (!ok) throw ArgumentError(message);
  }

  static int typeCode(PacketType t) => switch (t) {
        PacketType.sos => 0,
        PacketType.officialAlert => 1,
        PacketType.squadChat => 2,
        PacketType.squadLocation => 3,
        PacketType.zonePulse => 4,
        PacketType.lostPhone => 5,
        PacketType.directMessage => 6,
        PacketType.friendHandshake => 7,
        PacketType.unfriend => 8,
        PacketType.groupLeave => 9,
        PacketType.groupDelete => 10,
      };

  static PacketType typeFromCode(int code) => switch (code) {
        0 => PacketType.sos,
        1 => PacketType.officialAlert,
        2 => PacketType.squadChat,
        3 => PacketType.squadLocation,
        4 => PacketType.zonePulse,
        5 => PacketType.lostPhone,
        6 => PacketType.directMessage,
        7 => PacketType.friendHandshake,
        8 => PacketType.unfriend,
        9 => PacketType.groupLeave,
        10 => PacketType.groupDelete,
        _ => throw FormatException('Unknown packet type $code'),
      };

  Uint8List encode() {
    final sig = signature;
    final out =
        Uint8List(headerLength + payload.length + (sig?.length ?? 0));
    final view = ByteData.sublistView(out);
    out[0] = version;
    out[1] = (typeCode(type) << 4) | priority.index;
    out[2] = ttl;
    out[3] = hopCount;
    out.setRange(4, 12, msgId);
    out.setRange(12, 16, senderKeyId);
    view.setUint32(16, timestampSec, Endian.big);
    view.setInt16(20, geoHint.dx, Endian.big);
    view.setInt16(22, geoHint.dy, Endian.big);
    out[24] = payload.length;
    out.setRange(headerLength, headerLength + payload.length, payload);
    if (sig != null) out.setRange(headerLength + payload.length, out.length, sig);
    return out;
  }

  static MeshPacket decode(Uint8List bytes) {
    if (bytes.length < headerLength || bytes.length > maxLength) {
      throw FormatException('Bad packet length ${bytes.length}');
    }
    if (bytes[0] != version1) {
      throw FormatException('Unsupported version ${bytes[0]}');
    }
    final priorityCode = bytes[1] & 0x0F;
    if (priorityCode >= QoSPriority.values.length) {
      throw FormatException('Unknown priority $priorityCode');
    }
    final payloadLen = bytes[24];
    final rest = bytes.length - headerLength - payloadLen;
    if (rest != 0 && rest != signatureLength) {
      throw const FormatException('Payload length does not match packet');
    }
    final view = ByteData.sublistView(bytes);
    try {
      return MeshPacket(
        version: bytes[0],
        type: typeFromCode(bytes[1] >> 4),
        priority: QoSPriority.values[priorityCode],
        ttl: bytes[2],
        hopCount: bytes[3],
        msgId: Uint8List.fromList(bytes.sublist(4, 12)),
        senderKeyId: Uint8List.fromList(bytes.sublist(12, 16)),
        timestampSec: view.getUint32(16, Endian.big),
        geoHint: GeoDelta4(
          dx: view.getInt16(20, Endian.big),
          dy: view.getInt16(22, Endian.big),
        ),
        payload: Uint8List.fromList(
            bytes.sublist(headerLength, headerLength + payloadLen)),
        signature: rest == 0
            ? null
            : Uint8List.fromList(bytes.sublist(headerLength + payloadLen)),
      );
    } on ArgumentError catch (e) {
      throw FormatException('Invalid packet: ${e.message}');
    }
  }

  /// Header bytes `[0..1] || [4..<24]`: everything relays must not change.
  /// Used as AEAD associated data, so `ttl` and `hopCount` stay mutable.
  Uint8List immutableHeader() {
    final header = encode().sublist(0, headerLength);
    return concatBytes([header.sublist(0, 2), header.sublist(4, 24)]);
  }

  /// Bytes `[0 ..< 25 + payloadLen]` with `ttl` and `hopCount` zeroed (§4).
  Uint8List signingPreimage() {
    final bytes = encode().sublist(0, headerLength + payload.length);
    bytes[2] = 0;
    bytes[3] = 0;
    return bytes;
  }

  /// The copy a relay sends on: one hop further, one less TTL.
  MeshPacket forwarded() {
    if (ttl == 0) throw StateError('TTL expired; packet must not be relayed');
    return copyWith(ttl: ttl - 1, hopCount: hopCount >= 15 ? 15 : hopCount + 1);
  }

  String get msgIdHex => toHex(msgId);

  MeshPacket copyWith({
    int? ttl,
    int? hopCount,
    Uint8List? payload,
    Uint8List? signature,
  }) {
    return MeshPacket(
      version: version,
      type: type,
      priority: priority,
      ttl: ttl ?? this.ttl,
      hopCount: hopCount ?? this.hopCount,
      msgId: msgId,
      senderKeyId: senderKeyId,
      timestampSec: timestampSec,
      geoHint: geoHint,
      payload: payload ?? this.payload,
      signature: signature ?? this.signature,
    );
  }
}
