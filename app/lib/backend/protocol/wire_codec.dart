import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import '../../domain/models.dart';

/// Ghost Mode / unknown coordinate sentinel (`0x8000` = -32768) per PROTOCOL.md.
const int kGhostCoordSentinel = -32768;

/// Maximum wire size for a Plane 2 `MeshPacket` (fits in single BLE GATT MTU>=185 frame).
/// A signed packet may reach 280 bytes: an SOS carries a short description.
/// Unsigned packets stay within 180. The transport fragments what it must.
const int kMaxMeshPacketBytes = 280;
const int kBeaconFrameBytes = 18;
const int kMeshHeaderBytes = 25;
const int kEd25519SignatureBytes = 64;
const int kMaxSignedPayloadBytes = 191; // 25 + 191 + 64 = 280
const int kMaxUnsignedPayloadBytes = 155; // 25 + 155 = 180

/// 18-byte Plane 1 BeaconFrame (Big-Endian) matching `docs/protocol/app-packets.md` §3.
class BeaconFrame {
  final int version;
  final bool isSos;
  final bool isLostPhone;
  final bool isRelayEligible;
  final bool flashSyncActive;
  final bool isCharging;
  final int batteryBucket; // 0..7 (~12.5% steps)
  final int zoneId; // 0..31
  final Uint8List ephemeralNodeId; // 4 bytes
  final GeoDelta4 geoDelta; // 0x8000 sentinel => withheld/Ghost Mode
  final int neighborCount; // 0..255
  final int flashColorHue; // 0..255 quantized hue
  final Uint8List squadTag; // 6 bytes

  BeaconFrame({
    this.version = 1,
    required this.isSos,
    required this.isLostPhone,
    required this.isRelayEligible,
    required this.flashSyncActive,
    required this.isCharging,
    required this.batteryBucket,
    required this.zoneId,
    required this.ephemeralNodeId,
    required this.geoDelta,
    required this.neighborCount,
    required this.flashColorHue,
    required this.squadTag,
  }) {
    if (ephemeralNodeId.length != 4) {
      throw ArgumentError('ephemeralNodeId must be 4 bytes');
    }
    if (squadTag.length != 6) {
      throw ArgumentError('squadTag must be 6 bytes');
    }
  }

  bool get isGhostLocation =>
      geoDelta.dx == kGhostCoordSentinel || geoDelta.dy == kGhostCoordSentinel;

  String get ephemeralIdHex => WireCodec.bytesToHex(ephemeralNodeId);

  int get estimatedBatteryPct => ((batteryBucket.clamp(0, 7) * 100) / 7).round();

  static int batteryPctToBucket(int pct) =>
      ((pct.clamp(0, 100) * 7) / 100).round().clamp(0, 7);

  Uint8List encode() {
    final out = Uint8List(kBeaconFrameBytes);
    final bd = ByteData.sublistView(out);

    final flags = ((version & 0x07) << 5) |
        (isSos ? 1 << 4 : 0) |
        (isLostPhone ? 1 << 3 : 0) |
        (isRelayEligible ? 1 << 2 : 0) |
        (flashSyncActive ? 1 << 1 : 0) |
        (isCharging ? 1 : 0);
    out[0] = flags;
    out[1] = ((batteryBucket & 0x07) << 5) | (zoneId & 0x1F);
    out.setRange(2, 6, ephemeralNodeId);
    bd.setInt16(6, geoDelta.dx.clamp(-32768, 32767), Endian.big);
    bd.setInt16(8, geoDelta.dy.clamp(-32768, 32767), Endian.big);
    out[10] = neighborCount.clamp(0, 255);
    out[11] = flashColorHue.clamp(0, 255);
    out.setRange(12, 18, squadTag);
    return out;
  }

  static BeaconFrame decode(Uint8List bytes) {
    if (bytes.length != kBeaconFrameBytes) {
      throw FormatException(
        'BeaconFrame must be $kBeaconFrameBytes bytes, got ${bytes.length}',
      );
    }
    final bd = ByteData.sublistView(bytes);
    final b0 = bytes[0];
    final b1 = bytes[1];
    final version = (b0 >> 5) & 0x07;
    if (version != 1) {
      throw FormatException('Unsupported BeaconFrame version: $version');
    }
    return BeaconFrame(
      version: version,
      isSos: (b0 & (1 << 4)) != 0,
      isLostPhone: (b0 & (1 << 3)) != 0,
      isRelayEligible: (b0 & (1 << 2)) != 0,
      flashSyncActive: (b0 & (1 << 1)) != 0,
      isCharging: (b0 & 1) != 0,
      batteryBucket: (b1 >> 5) & 0x07,
      zoneId: b1 & 0x1F,
      ephemeralNodeId: Uint8List.fromList(bytes.sublist(2, 6)),
      geoDelta: GeoDelta4(
        dx: bd.getInt16(6, Endian.big),
        dy: bd.getInt16(8, Endian.big),
      ),
      neighborCount: bytes[10],
      flashColorHue: bytes[11],
      squadTag: Uint8List.fromList(bytes.sublist(12, 18)),
    );
  }
}

/// Plane 2 `MeshPacket` (max 180 bytes, Big-Endian) matching `docs/protocol/app-packets.md` §4.
class WireMeshPacket {
  final int version;
  final PacketType type;
  final QoSPriority priority;
  final int ttl;
  final int hopCount;
  final Uint8List msgIdBytes; // 8-byte UInt64
  final Uint8List senderKeyId; // 4-byte SHA256(pubKey)[0..4]
  final int timestampSec; // UInt32 UNIX epoch seconds
  final GeoDelta4 geoHint; // 0x8000 sentinel when unset
  final Uint8List payload;
  final Uint8List? signature; // 64 bytes for SOS, OfficialAlert, LostPhone

  WireMeshPacket({
    this.version = 1,
    required this.type,
    required this.priority,
    required this.ttl,
    required this.hopCount,
    required this.msgIdBytes,
    required this.senderKeyId,
    required this.timestampSec,
    required this.geoHint,
    required this.payload,
    this.signature,
  }) {
    if (msgIdBytes.length != 8) {
      throw ArgumentError('msgIdBytes must be 8 bytes');
    }
    if (senderKeyId.length != 4) {
      throw ArgumentError('senderKeyId must be 4 bytes');
    }
    if (signature != null && signature!.length != kEd25519SignatureBytes) {
      throw ArgumentError('signature must be 64 bytes when present');
    }
    final maxPayload =
        signature != null ? kMaxSignedPayloadBytes : kMaxUnsignedPayloadBytes;
    if (payload.length > maxPayload) {
      throw ArgumentError(
        'payload too large (${payload.length} > $maxPayload)',
      );
    }
  }

  static bool requiresSignature(PacketType type) =>
      type == PacketType.sos ||
      type == PacketType.officialAlert ||
      type == PacketType.lostPhone ||
      type == PacketType.unfriend ||
      type == PacketType.groupLeave ||
      type == PacketType.groupDelete;

  /// The same header around another payload. A packet is built in two
  /// steps: the header first, because the encryption authenticates it
  /// ([aeadAad]), then the header again around the ciphertext.
  WireMeshPacket withPayload(Uint8List payload) => WireMeshPacket(
        version: version,
        type: type,
        priority: priority,
        ttl: ttl,
        hopCount: hopCount,
        msgIdBytes: msgIdBytes,
        senderKeyId: senderKeyId,
        timestampSec: timestampSec,
        geoHint: geoHint,
        payload: payload,
        signature: signature,
      );

  String get msgIdHex => WireCodec.bytesToHex(msgIdBytes);
  String get senderKeyIdHex => WireCodec.bytesToHex(senderKeyId);

  bool get hasValidGeoHint =>
      geoHint.dx != kGhostCoordSentinel && geoHint.dy != kGhostCoordSentinel;

  WireMeshPacket copyForwarded() {
    return WireMeshPacket(
      version: version,
      type: type,
      priority: priority,
      ttl: (ttl - 1).clamp(0, 15),
      hopCount: (hopCount + 1).clamp(0, 15),
      msgIdBytes: msgIdBytes,
      senderKeyId: senderKeyId,
      timestampSec: timestampSec,
      geoHint: geoHint,
      payload: payload,
      signature: signature,
    );
  }

  Uint8List encodeWithoutSignature() {
    final out = Uint8List(kMeshHeaderBytes + payload.length);
    final bd = ByteData.sublistView(out);
    out[0] = version & 0xFF;
    out[1] = ((type.index & 0x0F) << 4) | (priority.index & 0x0F);
    out[2] = ttl.clamp(0, 15);
    out[3] = hopCount.clamp(0, 15);
    out.setRange(4, 12, msgIdBytes);
    out.setRange(12, 16, senderKeyId);
    bd.setUint32(16, timestampSec & 0xFFFFFFFF, Endian.big);
    bd.setInt16(20, geoHint.dx.clamp(-32768, 32767), Endian.big);
    bd.setInt16(22, geoHint.dy.clamp(-32768, 32767), Endian.big);
    out[24] = payload.length;
    out.setRange(25, 25 + payload.length, payload);
    return out;
  }

  /// Relay-safe signature preimage: bytes [0 ..< 25 + payloadLen] with offsets 2 (ttl) and 3 (hopCount) zeroed.
  Uint8List signaturePreimage() {
    final pre = encodeWithoutSignature();
    pre[2] = 0x00;
    pre[3] = 0x00;
    return pre;
  }

  /// Squad AEAD Associated Authenticated Data: header bytes [0..1] || [4..<24].
  Uint8List aeadAad() {
    final hdr = encodeWithoutSignature();
    final aad = Uint8List(22);
    aad[0] = hdr[0];
    aad[1] = hdr[1];
    aad.setRange(2, 22, hdr.sublist(4, 24));
    return aad;
  }

  Uint8List encode() {
    final base = encodeWithoutSignature();
    final sig = signature;
    if (sig == null) return base;
    final out = Uint8List(base.length + sig.length);
    out.setRange(0, base.length, base);
    out.setRange(base.length, out.length, sig);
    return out;
  }

  WireMeshPacket withSignature(Uint8List sig) {
    return WireMeshPacket(
      version: version,
      type: type,
      priority: priority,
      ttl: ttl,
      hopCount: hopCount,
      msgIdBytes: msgIdBytes,
      senderKeyId: senderKeyId,
      timestampSec: timestampSec,
      geoHint: geoHint,
      payload: payload,
      signature: sig,
    );
  }

  static WireMeshPacket decode(Uint8List bytes) {
    if (bytes.length < kMeshHeaderBytes || bytes.length > kMaxMeshPacketBytes) {
      throw FormatException(
        'Invalid MeshPacket length: ${bytes.length} (expected $kMeshHeaderBytes..$kMaxMeshPacketBytes)',
      );
    }
    final version = bytes[0];
    if (version != 1) {
      throw FormatException('Unsupported MeshPacket version: $version');
    }
    final typeIdx = (bytes[1] >> 4) & 0x0F;
    final prioIdx = bytes[1] & 0x0F;
    if (typeIdx >= PacketType.values.length) {
      throw FormatException('Unknown PacketType code: $typeIdx');
    }
    if (prioIdx >= QoSPriority.values.length) {
      throw FormatException('Unknown QoSPriority code: $prioIdx');
    }
    final type = PacketType.values[typeIdx];
    final priority = QoSPriority.values[prioIdx];
    final bd = ByteData.sublistView(bytes);
    final payloadLen = bytes[24];
    final expectedTotalSigned =
        kMeshHeaderBytes + payloadLen + kEd25519SignatureBytes;
    final expectedTotalUnsigned = kMeshHeaderBytes + payloadLen;

    Uint8List? sig;
    if (bytes.length == expectedTotalSigned) {
      if (payloadLen > kMaxSignedPayloadBytes) {
        throw FormatException('Signed payload exceeds max: $payloadLen');
      }
      sig = Uint8List.fromList(
        bytes.sublist(expectedTotalUnsigned, expectedTotalSigned),
      );
    } else if (bytes.length == expectedTotalUnsigned) {
      if (payloadLen > kMaxUnsignedPayloadBytes) {
        throw FormatException('Unsigned payload exceeds max: $payloadLen');
      }
      if (requiresSignature(type)) {
        throw FormatException('Missing mandatory 64B Ed25519 signature for $type');
      }
    } else {
      throw FormatException(
        'Payload length mismatch: payloadLen=$payloadLen vs packetBytes=${bytes.length}',
      );
    }

    return WireMeshPacket(
      version: version,
      type: type,
      priority: priority,
      ttl: bytes[2] & 0x0F,
      hopCount: bytes[3] & 0x0F,
      msgIdBytes: Uint8List.fromList(bytes.sublist(4, 12)),
      senderKeyId: Uint8List.fromList(bytes.sublist(12, 16)),
      timestampSec: bd.getUint32(16, Endian.big),
      geoHint: GeoDelta4(
        dx: bd.getInt16(20, Endian.big),
        dy: bd.getInt16(22, Endian.big),
      ),
      payload: Uint8List.fromList(bytes.sublist(25, 25 + payloadLen)),
      signature: sig,
    );
  }
}

/// Compact payload codecs keeping payloads within the 91B / 127B BLE wire budget.
class WireCodec {
  static String bytesToHex(Uint8List bytes) => bytes
      .map((b) => b.toRadixString(16).padLeft(2, '0'))
      .join();

  static Uint8List hexToBytes(String hex) {
    final clean = hex.trim();
    if (clean.length.isOdd) {
      throw FormatException('Odd hex string length: ${clean.length}');
    }
    final out = Uint8List(clean.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      out[i] = int.parse(clean.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }

  /// Truncates UTF-8 text cleanly without splitting multi-byte code points.
  static Uint8List encodeUtf8Bounded(String text, int maxBytes) {
    final encoded = utf8.encode(text);
    if (encoded.length <= maxBytes) {
      return Uint8List.fromList(encoded);
    }
    var end = maxBytes;
    while (end > 0 && (encoded[end] & 0xC0) == 0x80) {
      end--;
    }
    return Uint8List.fromList(encoded.sublist(0, end));
  }

  /// Squad plaintext subtype for an encrypted position update (`squadLocation`).
  static const int squadSubtypePosition = 3;

  /// Encrypted position, the only way a location leaves the phone:
  /// `[0x00 (no conversation), 0x03, dx(2B), dy(2B), battery(1B), flags(1B)]`,
  /// big-endian. flags bit 0 = needs help, bit 1 = ghost mode (wipes any
  /// previously stored location on recipients; coordinates are zeroed).
  /// Sealed with the squad or DM key, so relays carry it without reading it.
  static Uint8List encodePositionPlaintext({
    required GeoDelta4 delta,
    required int batteryPct,
    bool needsHelp = false,
    bool isGhost = false,
  }) {
    final out = Uint8List(8);
    final bd = ByteData.sublistView(out);
    out[0] = 0;
    out[1] = squadSubtypePosition;
    final sentDx = isGhost ? 0 : delta.dx.clamp(-32768, 32767);
    final sentDy = isGhost ? 0 : delta.dy.clamp(-32768, 32767);
    bd.setInt16(2, sentDx, Endian.big);
    bd.setInt16(4, sentDy, Endian.big);
    out[6] = batteryPct.clamp(0, 100);
    out[7] = (needsHelp ? 1 : 0) | (isGhost ? 2 : 0);
    return out;
  }

  /// Null if [plain] is not a position update.
  static ({GeoDelta4 delta, int batteryPct, bool needsHelp, bool isGhost})?
      decodePositionPlaintext(Uint8List plain) {
    if (plain.length != 8 || plain[0] != 0 || plain[1] != squadSubtypePosition) {
      return null;
    }
    final bd = ByteData.sublistView(plain);
    final isGhost = (plain[7] & 2) != 0;
    return (
      delta: isGhost
          ? const GeoDelta4(dx: 0, dy: 0)
          : GeoDelta4(
              dx: bd.getInt16(2, Endian.big),
              dy: bd.getInt16(4, Endian.big),
            ),
      batteryPct: plain[6].clamp(0, 100),
      needsHelp: (plain[7] & 1) == 1,
      isGhost: isGhost,
    );
  }

  /// Encodes chat / meeting / status payload.
  /// Legacy (no senderName): `[convLen(1B), convId, kind(1B), text]`.
  /// With senderName: `[convLen(1B), convId, kind|0x80(1B), nameLen(1B), name, text]`.
  static Uint8List encodeSquadPlaintext({
    required String conversationId,
    required int subtype, // 0=chat, 1=meeting, 2=quickStatus
    required String text,
    String? senderName,
    int maxPlaintextBytes = 127, // 127 + 28 (nonce+tag) = 155 max unsigned
  }) {
    final convBytes = encodeUtf8Bounded(conversationId, 32);
    final cleanName = senderName?.trim() ?? '';
    if (cleanName.isEmpty) {
      final headerLen = 2 + convBytes.length;
      final textBytes = encodeUtf8Bounded(text, maxPlaintextBytes - headerLen);
      final out = Uint8List(headerLen + textBytes.length);
      out[0] = convBytes.length;
      out.setRange(1, 1 + convBytes.length, convBytes);
      out[1 + convBytes.length] = subtype & 0x7F;
      out.setRange(headerLen, out.length, textBytes);
      return out;
    }

    final maxNameBudget =
        math.max(0, math.min(32, maxPlaintextBytes - (3 + convBytes.length)));
    final nameBytes = encodeUtf8Bounded(cleanName, maxNameBudget);
    final headerLen = 3 + convBytes.length + nameBytes.length;
    final textBytes = encodeUtf8Bounded(
      text,
      math.max(0, maxPlaintextBytes - headerLen),
    );
    final out = Uint8List(headerLen + textBytes.length);
    out[0] = convBytes.length;
    out.setRange(1, 1 + convBytes.length, convBytes);
    out[1 + convBytes.length] = (subtype & 0x7F) | 0x80;
    out[2 + convBytes.length] = nameBytes.length;
    out.setRange(3 + convBytes.length, headerLen, nameBytes);
    out.setRange(headerLen, out.length, textBytes);
    return out;
  }

  static ({String conversationId, int subtype, String text, String? senderName})
      decodeSquadPlaintext(Uint8List plain) {
    if (plain.length < 2) {
      throw const FormatException('Squad plaintext too short');
    }
    final convLen = plain[0];
    if (2 + convLen > plain.length) {
      throw const FormatException('Corrupt squad plaintext header');
    }
    final convId = utf8.decode(plain.sublist(1, 1 + convLen), allowMalformed: true);
    final rawSubtype = plain[1 + convLen];
    final hasSenderName = (rawSubtype & 0x80) != 0;
    final subtype = rawSubtype & 0x7F;
    if (!hasSenderName) {
      final text = utf8.decode(plain.sublist(2 + convLen), allowMalformed: true);
      return (conversationId: convId, subtype: subtype, text: text, senderName: null);
    }
    if (3 + convLen > plain.length) {
      throw const FormatException('Corrupt squad plaintext sender header');
    }
    final nameLen = plain[2 + convLen];
    final textStart = 3 + convLen + nameLen;
    if (textStart > plain.length) {
      throw const FormatException('Corrupt squad plaintext sender name');
    }
    final decodedName = nameLen == 0
        ? null
        : utf8.decode(plain.sublist(3 + convLen, textStart), allowMalformed: true).trim();
    final text = utf8.decode(plain.sublist(textStart), allowMalformed: true);
    return (
      conversationId: convId,
      subtype: subtype,
      text: text,
      senderName: (decodedName == null || decodedName.isEmpty) ? null : decodedName,
    );
  }

  /// Bytes of the sender's Ed25519 public key at the start of an SOS payload.
  static const int kSosPublicKeyBytes = 32;

  /// Text bytes of an SOS without a description, as before descriptions
  /// existed: such an SOS is byte-for-byte what it always was.
  static const int kSosPlainTextBytes = 59;

  /// Longest description the SOS screen accepts, in characters.
  static const int kSosDescriptionChars = 70;

  /// Signed SOS payload:
  /// `senderEd25519PublicKey (32 B) || "name|blood|allergies|note"` (<= 59 B),
  /// or, with a description typed by the sender,
  /// `... || "name|blood|allergies|note|description"` (<= 159 B), where each
  /// of the first four fields is cut short so the description always fits.
  /// Carrying the key lets ANY phone verify the signature and relay the SOS,
  /// not only the sender's friends; it must hash to the header's senderKeyId.
  static Uint8List encodeSosPayload({
    required Uint8List senderPublicKey,
    required String senderName,
    required String bloodType,
    required String allergies,
    required String emergencyNote,
    String description = '',
  }) {
    if (senderPublicKey.length != kSosPublicKeyBytes) {
      throw ArgumentError('senderPublicKey must be 32 bytes');
    }
    final note = description.replaceAll('|', '/').trim();
    final Uint8List text;
    if (note.isEmpty) {
      text = encodeUtf8Bounded(
        '$senderName|$bloodType|$allergies|$emergencyNote',
        kSosPlainTextBytes,
      );
    } else {
      String cut(String value, int maxBytes) => utf8
          .decode(encodeUtf8Bounded(value.replaceAll('|', '/').trim(), maxBytes))
          .trim();
      final head = '${cut(senderName, 24)}|${cut(bloodType, 4)}|'
          '${cut(allergies, 24)}|${cut(emergencyNote, 30)}|';
      text = encodeUtf8Bounded(
        '$head$note',
        kMaxSignedPayloadBytes - kSosPublicKeyBytes,
      );
    }
    final out = Uint8List(kSosPublicKeyBytes + text.length);
    out.setRange(0, kSosPublicKeyBytes, senderPublicKey);
    out.setRange(kSosPublicKeyBytes, out.length, text);
    return out;
  }

  /// The sender's public key from an SOS payload, or null if too short.
  static Uint8List? sosSenderPublicKey(Uint8List payload) =>
      payload.length < kSosPublicKeyBytes
          ? null
          : Uint8List.fromList(payload.sublist(0, kSosPublicKeyBytes));

  static ({
    String senderName,
    String bloodType,
    String allergies,
    String emergencyNote,
    String description,
  }) decodeSosPayload(Uint8List bytes) {
    final text = bytes.length < kSosPublicKeyBytes
        ? Uint8List(0)
        : bytes.sublist(kSosPublicKeyBytes);
    final raw = utf8.decode(text, allowMalformed: true);
    final parts = raw.split('|');
    return (
      senderName: parts.isNotEmpty ? parts[0] : 'SOS',
      bloodType: parts.length > 1 ? parts[1] : '?',
      allergies: parts.length > 2 ? parts[2] : '',
      emergencyNote: parts.length > 3 ? parts[3] : '',
      description: parts.length > 4 ? parts.sublist(4).join('|') : '',
    );
  }

  /// Encodes signed Official Alert / Lost&Found payload inside <= 91 bytes.
  static Uint8List encodeOfficialPayload({
    required int subtype, // 0=emergency, 1=lostFoundByName
    required String text,
  }) {
    final textBytes = encodeUtf8Bounded(text, kMaxSignedPayloadBytes - 1);
    final out = Uint8List(1 + textBytes.length);
    out[0] = subtype & 0xFF;
    out.setRange(1, out.length, textBytes);
    return out;
  }

  static ({int subtype, String text}) decodeOfficialPayload(Uint8List bytes) {
    if (bytes.isEmpty) {
      return (subtype: 0, text: '');
    }
    return (
      subtype: bytes[0],
      text: utf8.decode(bytes.sublist(1), allowMalformed: true),
    );
  }

  /// Encodes anonymous `ZonePulse` (3 bytes).
  static Uint8List encodeZonePulse({
    required int zoneId,
    required bool isHype,
    required int neighborCount,
  }) {
    return Uint8List.fromList([
      zoneId.clamp(0, 255),
      isHype ? 1 : 0,
      neighborCount.clamp(0, 255),
    ]);
  }

  static ({int zoneId, bool isHype, int neighborCount}) decodeZonePulse(
    Uint8List bytes,
  ) {
    if (bytes.length < 3) {
      throw const FormatException('ZonePulse requires 3 bytes');
    }
    return (
      zoneId: bytes[0],
      isHype: bytes[1] == 1,
      neighborCount: bytes[2],
    );
  }

  /// Encodes signed `LostPhone` private AirTag report (9 bytes).
  static Uint8List encodeLostPhonePayload({
    required bool isLost,
    required Uint8List targetKeyId, // 4 bytes
    required GeoDelta4 delta,
  }) {
    final out = Uint8List(9);
    final bd = ByteData.sublistView(out);
    out[0] = isLost ? 1 : 0;
    out.setRange(1, 5, targetKeyId.sublist(0, 4));
    bd.setInt16(5, delta.dx.clamp(-32768, 32767), Endian.big);
    bd.setInt16(7, delta.dy.clamp(-32768, 32767), Endian.big);
    return out;
  }

  static ({bool isLost, Uint8List targetKeyId, GeoDelta4 delta})
      decodeLostPhonePayload(Uint8List bytes) {
    if (bytes.length < 9) {
      throw const FormatException('LostPhone payload requires 9 bytes');
    }
    final bd = ByteData.sublistView(bytes);
    return (
      isLost: bytes[0] == 1,
      targetKeyId: Uint8List.fromList(bytes.sublist(1, 5)),
      delta: GeoDelta4(
        dx: bd.getInt16(5, Endian.big),
        dy: bd.getInt16(7, Endian.big),
      ),
    );
  }

  /// 1-scan QR Friend Handshake payload (<= 109 bytes, fits in one unsigned 180B BLE frame):
  /// `targetKeyId (4B) || senderDhPub (32B) || senderSignPub (32B) || nameLen (1B) || nameUtf8 (<=40B)`
  static Uint8List encodeFriendHandshakePayload({
    required Uint8List targetKeyId,
    required Uint8List senderDhPub,
    required Uint8List senderSignPub,
    required String senderName,
  }) {
    if (targetKeyId.length != 4 ||
        senderDhPub.length != 32 ||
        senderSignPub.length != 32) {
      throw ArgumentError('Invalid key lengths for friend handshake');
    }
    final nameBytes = encodeUtf8Bounded(senderName.trim(), 40);
    final out = Uint8List(4 + 32 + 32 + 1 + nameBytes.length);
    out.setRange(0, 4, targetKeyId);
    out.setRange(4, 36, senderDhPub);
    out.setRange(36, 68, senderSignPub);
    out[68] = nameBytes.length;
    out.setRange(69, 69 + nameBytes.length, nameBytes);
    return out;
  }

  static ({
    Uint8List targetKeyId,
    Uint8List senderDhPub,
    Uint8List senderSignPub,
    String senderName,
  }) decodeFriendHandshakePayload(Uint8List bytes) {
    if (bytes.length < 69) {
      throw const FormatException('FriendHandshake payload requires >= 69 bytes');
    }
    final nameLen = bytes[68];
    if (69 + nameLen > bytes.length) {
      throw const FormatException('FriendHandshake name length exceeds payload');
    }
    final name = utf8.decode(
      bytes.sublist(69, 69 + nameLen),
      allowMalformed: true,
    );
    return (
      targetKeyId: Uint8List.fromList(bytes.sublist(0, 4)),
      senderDhPub: Uint8List.fromList(bytes.sublist(4, 36)),
      senderSignPub: Uint8List.fromList(bytes.sublist(36, 68)),
      senderName: name.isEmpty ? 'Prieten' : name,
    );
  }

  /// Signed Unfriend payload (4 bytes):
  /// `targetKeyId (4B)` — `0x00000000` means unfriend ALL peers (account reset/burn).
  static Uint8List encodeUnfriendPayload({Uint8List? targetKeyId}) {
    if (targetKeyId == null) return Uint8List(4);
    if (targetKeyId.length != 4) {
      throw ArgumentError('targetKeyId must be 4 bytes');
    }
    return Uint8List.fromList(targetKeyId);
  }

  static ({Uint8List targetKeyId, bool isAllFriends}) decodeUnfriendPayload(
    Uint8List bytes,
  ) {
    if (bytes.length < 4) {
      throw const FormatException('Unfriend payload requires 4 bytes');
    }
    final keyId = Uint8List.fromList(bytes.sublist(0, 4));
    final isAll =
        keyId[0] == 0 && keyId[1] == 0 && keyId[2] == 0 && keyId[3] == 0;
    return (targetKeyId: keyId, isAllFriends: isAll);
  }

  /// Signed GroupLeave payload (`32 + 1 + convIdLen` bytes, <= 73 bytes):
  /// `senderPublicKey (32B) || convIdLen (1B) || convIdUtf8 (<=40B)`
  static Uint8List encodeGroupLeavePayload({
    required Uint8List senderPublicKey,
    required String conversationId,
  }) {
    if (senderPublicKey.length != 32) {
      throw ArgumentError('senderPublicKey must be 32 bytes');
    }
    final idBytes = encodeUtf8Bounded(conversationId.trim(), 40);
    final out = Uint8List(32 + 1 + idBytes.length);
    out.setRange(0, 32, senderPublicKey);
    out[32] = idBytes.length;
    out.setRange(33, 33 + idBytes.length, idBytes);
    return out;
  }

  static ({Uint8List senderPublicKey, String conversationId})
      decodeGroupLeavePayload(Uint8List bytes) {
    if (bytes.length < 33) {
      throw const FormatException('GroupLeave payload requires >= 33 bytes');
    }
    final pub = Uint8List.fromList(bytes.sublist(0, 32));
    final len = bytes[32];
    if (33 + len > bytes.length) {
      throw const FormatException('GroupLeave conversationId truncated');
    }
    final convId = utf8.decode(
      bytes.sublist(33, 33 + len),
      allowMalformed: true,
    );
    return (senderPublicKey: pub, conversationId: convId);
  }

  /// Signed GroupDelete payload (admin-only): same compact self-signed layout
  /// as GroupLeave (`adminPublicKey (32B) || convIdLen (1B) || convIdUtf8`).
  static Uint8List encodeGroupDeletePayload({
    required Uint8List adminPublicKey,
    required String conversationId,
  }) =>
      encodeGroupLeavePayload(
        senderPublicKey: adminPublicKey,
        conversationId: conversationId,
      );

  static ({Uint8List adminPublicKey, String conversationId})
      decodeGroupDeletePayload(Uint8List bytes) {
    final decoded = decodeGroupLeavePayload(bytes);
    return (
      adminPublicKey: decoded.senderPublicKey,
      conversationId: decoded.conversationId,
    );
  }
}
