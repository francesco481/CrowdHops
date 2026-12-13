import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';
import '../../domain/geo.dart';
import '../../domain/models.dart';
import '../crypto/mesh_crypto.dart';
import '../protocol/wire_codec.dart';
import 'mesh_transport.dart';

class VirtualPeerNode {
  final String id;
  final String name;
  final Uint8List seed;
  SimpleKeyPair? keyPair;
  Uint8List? pubKey;
  Uint8List? senderKeyId;
  GeoDelta4 delta;
  int batteryPct;
  final int flashHue;
  bool flashSyncActive;

  VirtualPeerNode({
    required this.id,
    required this.name,
    required this.seed,
    required this.delta,
    required this.batteryPct,
    required this.flashHue,
    this.flashSyncActive = false,
  });
}

/// Real wire-level loopback transport used on Web / single-device dev / tests.
/// Virtual festival peers generate real 18-byte `BeaconFrame`s and real AES-256-GCM /
/// Ed25519 `MeshPacket`s so every message passes through `WireCodec` & `MeshCrypto`.
class LoopbackSimTransport implements MeshTransport {
  final MeshCrypto crypto;
  final Uint8List squadRootKey;
  final bool autoTick;
  final bool emitVirtualCrowd;

  final _beaconCtrl = StreamController<InboundBeaconEvent>.broadcast();
  final _packetCtrl = StreamController<InboundPacketEvent>.broadcast();
  final _peerCountCtrl = StreamController<int>.broadcast();
  final _gnssCtrl = StreamController<GeoDelta4>.broadcast();

  final List<VirtualPeerNode> virtualPeers = [
    VirtualPeerNode(
      id: 'f-alex',
      name: 'Alex',
      seed: Uint8List.fromList(List<int>.generate(32, (i) => (0x21 + i) & 0xFF)),
      delta: const GeoDelta4(dx: -80, dy: -32),
      batteryPct: 68,
      flashHue: 328,
    ),
    VirtualPeerNode(
      id: 'f-mara',
      name: 'Mara',
      seed: Uint8List.fromList(List<int>.generate(32, (i) => (0x41 + i) & 0xFF)),
      delta: const GeoDelta4(dx: 105, dy: 82),
      batteryPct: 44,
      flashHue: 185,
    ),
    VirtualPeerNode(
      id: 'f-vlad',
      name: 'Vlad',
      seed: Uint8List.fromList(List<int>.generate(32, (i) => (0x61 + i) & 0xFF)),
      delta: const GeoDelta4(dx: -148, dy: 28),
      batteryPct: 12,
      flashHue: 155,
    ),
  ];

  Timer? _tickTimer;
  int _tickCount = 0;
  bool _started = false;
  SimpleKeyPair? _organizerKeyPair;

  LoopbackSimTransport({
    required this.crypto,
    required this.squadRootKey,
    this.autoTick = true,
    this.emitVirtualCrowd = true,
  });

  @override
  Stream<InboundBeaconEvent> get inboundBeacons => _beaconCtrl.stream;

  @override
  Stream<InboundPacketEvent> get inboundPackets => _packetCtrl.stream;

  @override
  Stream<int> get peerCountStream => _peerCountCtrl.stream;

  @override
  Stream<GeoDelta4> get gnssDeltaStream => _gnssCtrl.stream;

  @override
  bool get isNativeHardware => false;

  @override
  int get connectedPeerCount => emitVirtualCrowd ? 38 + (_tickCount % 7) : 0;

  @override
  Future<bool> requestPermissions() async => true;

  @override
  Future<void> start({required String displayName}) async {
    if (_started) return;
    _started = true;
    await demoOrganizerPublicKey();
    for (final p in virtualPeers) {
      p.keyPair ??= await crypto.keyPairFromSeed(p.seed);
      p.pubKey ??= await crypto.publicKeyBytes(p.keyPair!);
      p.senderKeyId ??= await crypto.computeSenderKeyId(p.pubKey!);
    }
    _peerCountCtrl.add(connectedPeerCount);
    await emitBeaconWave();

    if (autoTick) {
      _tickTimer = Timer.periodic(const Duration(seconds: 4), (_) {
        emitBeaconWave();
      });
    }
  }

  @override
  Future<void> stop() async {
    _started = false;
    _tickTimer?.cancel();
    _tickTimer = null;
  }

  @override
  Future<void> updateLocalBeacon(Uint8List beaconFrame18) async {
    // Validates wire framing even in loopback mode.
    BeaconFrame.decode(beaconFrame18);
  }

  @override
  Future<void> broadcastPacket(Uint8List packetBytes, {String? slot}) async {
    // Validates wire framing on egress.
    WireMeshPacket.decode(packetBytes);
  }

  @override
  Future<void> sendPacketToPeer(String peerId, Uint8List packetBytes, {String? slot}) async {
    WireMeshPacket.decode(packetBytes);
  }

  Future<void> emitBeaconWave() async {
    _tickCount++;
    if (!emitVirtualCrowd) {
      if (!_peerCountCtrl.isClosed) {
        _peerCountCtrl.add(0);
      }
      return;
    }
    final unixSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    for (var i = 0; i < virtualPeers.length; i++) {
      final p = virtualPeers[i];
      if (p.batteryPct > 15) {
        final angle = _tickCount * 0.4 + i * 2.1;
        p.delta = clampGeoDelta4(
          p.delta.dx + (math.cos(angle) * 3).round(),
          p.delta.dy + (math.sin(angle) * 3).round(),
        );
      }
      final ephem = await crypto.computeEphemeralNodeId(p.seed, unixSec);
      final tag = await crypto.computeSquadTag(squadRootKey, ephem);
      final frame = BeaconFrame(
        isSos: false,
        isLostPhone: false,
        isRelayEligible: p.batteryPct >= 45,
        flashSyncActive: p.flashSyncActive,
        isCharging: false,
        batteryBucket: BeaconFrame.batteryPctToBucket(p.batteryPct),
        zoneId: (i + 1) & 0x1F,
        ephemeralNodeId: ephem,
        // Beacons never carry coordinates (location privacy, PROTOCOL.md §3).
        geoDelta: const GeoDelta4(dx: kGhostCoordSentinel, dy: kGhostCoordSentinel),
        neighborCount: 40 + i * 18,
        flashColorHue: (p.flashHue * 255 / 360).round().clamp(0, 255),
        squadTag: tag,
      );
      if (!_beaconCtrl.isClosed) {
        _beaconCtrl.add(
          InboundBeaconEvent(
            peerId: p.id,
            frame: BeaconFrame.decode(frame.encode()),
            rssi: -52 - i * 11,
          ),
        );
      }
    }
    if (!_peerCountCtrl.isClosed) {
      _peerCountCtrl.add(connectedPeerCount);
    }
    // Positions travel encrypted with the squad key, like on real phones.
    for (var i = 0; i < virtualPeers.length; i++) {
      await emitEncryptedPosition(peerIndex: i);
    }
  }

  /// Emits a virtual peer's position as a squad-encrypted `squadLocation`
  /// packet (hopCount 0: received straight from that peer).
  Future<void> emitEncryptedPosition({int peerIndex = 0}) async {
    final p = virtualPeers[peerIndex % virtualPeers.length];
    p.keyPair ??= await crypto.keyPairFromSeed(p.seed);
    p.pubKey ??= await crypto.publicKeyBytes(p.keyPair!);
    p.senderKeyId ??= await crypto.computeSenderKeyId(p.pubKey!);

    final stub = WireMeshPacket(
      type: PacketType.squadLocation,
      priority: QoSPriority.normalP2,
      ttl: 6,
      hopCount: 0,
      msgIdBytes: crypto.randomBytes(8),
      senderKeyId: p.senderKeyId!,
      timestampSec: DateTime.now().millisecondsSinceEpoch ~/ 1000,
      geoHint: const GeoDelta4(dx: kGhostCoordSentinel, dy: kGhostCoordSentinel),
      payload: Uint8List(0),
    );
    final enc = await crypto.encryptSquadPayload(
      squadRootKey: squadRootKey,
      plaintext: WireCodec.encodePositionPlaintext(
        delta: p.delta,
        batteryPct: p.batteryPct,
      ),
      aad: stub.aeadAad(),
    );
    final packet = WireMeshPacket(
      type: stub.type,
      priority: stub.priority,
      ttl: stub.ttl,
      hopCount: stub.hopCount,
      msgIdBytes: stub.msgIdBytes,
      senderKeyId: stub.senderKeyId,
      timestampSec: stub.timestampSec,
      geoHint: stub.geoHint,
      payload: enc,
    );
    if (!_packetCtrl.isClosed) {
      _packetCtrl.add(InboundPacketEvent(peerId: p.id, rawPacket: packet.encode()));
    }
  }

  /// Emits a real AES-256-GCM encrypted `SquadChat` packet from a virtual peer.
  Future<void> emitEncryptedSquadChat({
    int peerIndex = 0,
    required String conversationId,
    required String text,
  }) async {
    final p = virtualPeers[peerIndex % virtualPeers.length];
    p.keyPair ??= await crypto.keyPairFromSeed(p.seed);
    p.pubKey ??= await crypto.publicKeyBytes(p.keyPair!);
    p.senderKeyId ??= await crypto.computeSenderKeyId(p.pubKey!);

    final plain = WireCodec.encodeSquadPlaintext(
      conversationId: conversationId,
      subtype: 0,
      text: text,
    );
    final stub = WireMeshPacket(
      type: PacketType.squadChat,
      priority: QoSPriority.normalP2,
      ttl: 5,
      hopCount: 2,
      msgIdBytes: crypto.randomBytes(8),
      senderKeyId: p.senderKeyId!,
      timestampSec: DateTime.now().millisecondsSinceEpoch ~/ 1000,
      geoHint: const GeoDelta4(dx: kGhostCoordSentinel, dy: kGhostCoordSentinel),
      payload: Uint8List(0),
    );
    final enc = await crypto.encryptSquadPayload(
      squadRootKey: squadRootKey,
      plaintext: plain,
      aad: stub.aeadAad(),
    );
    final packet = WireMeshPacket(
      type: stub.type,
      priority: stub.priority,
      ttl: stub.ttl,
      hopCount: stub.hopCount,
      msgIdBytes: stub.msgIdBytes,
      senderKeyId: stub.senderKeyId,
      timestampSec: stub.timestampSec,
      geoHint: stub.geoHint,
      payload: enc,
    );
    if (!_packetCtrl.isClosed) {
      _packetCtrl.add(
        InboundPacketEvent(peerId: p.id, rawPacket: packet.encode()),
      );
    }
  }

  /// Public key of this simulation's stand-in organizer. The key pair is
  /// random per run, so no organizer secret ships in the app; only a service
  /// running on this loopback transport trusts it (real phones trust only
  /// kOrganizerPublicKeyHex).
  Future<Uint8List> demoOrganizerPublicKey() async {
    _organizerKeyPair ??= await crypto.keyPairFromSeed(crypto.randomBytes(32));
    return crypto.publicKeyBytes(_organizerKeyPair!);
  }

  /// Emits an Ed25519-signed (or intentionally spoofed) OfficialAlert wire packet.
  Future<void> emitOfficialAlertPacket({
    required String text,
    int subtype = 0,
    bool spoofed = false,
  }) async {
    final orgPub = await demoOrganizerPublicKey();
    final orgKeyId = await crypto.computeSenderKeyId(orgPub);

    final unsigned = WireMeshPacket(
      type: PacketType.officialAlert,
      priority: QoSPriority.highP1,
      ttl: 10,
      hopCount: 1,
      msgIdBytes: crypto.randomBytes(8),
      senderKeyId: orgKeyId,
      timestampSec: DateTime.now().millisecondsSinceEpoch ~/ 1000,
      geoHint: const GeoDelta4(dx: kGhostCoordSentinel, dy: kGhostCoordSentinel),
      payload: WireCodec.encodeOfficialPayload(subtype: subtype, text: text),
      signature: Uint8List(kEd25519SignatureBytes),
    );

    final signerKey = spoofed
        ? await crypto.keyPairFromSeed(crypto.randomBytes(32))
        : _organizerKeyPair!;
    final signed = await crypto.signPacket(unsigned, signerKey);
    if (!_packetCtrl.isClosed) {
      _packetCtrl.add(
        InboundPacketEvent(peerId: 'org-gateway', rawPacket: signed.encode()),
      );
    }
  }

  @override
  ({bool saved, int custody})? packetProgress(String msgIdHex) => null;

  @override
  void dispose() {
    _tickTimer?.cancel();
    _beaconCtrl.close();
    _packetCtrl.close();
    _peerCountCtrl.close();
    _gnssCtrl.close();
  }
}
