// Shared helpers for tests that run the real LocalMeshService on a fake radio.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crowdhops/backend/crypto/mesh_crypto.dart';
import 'package:crowdhops/backend/local_mesh_service.dart';
import 'package:crowdhops/backend/protocol/wire_codec.dart';
import 'package:crowdhops/backend/storage/local_store.dart';
import 'package:crowdhops/backend/transport/mesh_transport.dart';
import 'package:crowdhops/crypto/key_vault.dart';
import 'package:crowdhops/domain/models.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
/// Records every byte a phone puts on air and lets the test deliver packets
/// and beacons to it, as a neighbour would.
class RecordingTransport implements MeshTransport {
  @override
  ({bool saved, int custody})? packetProgress(String msgIdHex) => null;

  final beacons = <Uint8List>[];
  final sent = <Uint8List>[];
  final _beaconCtrl = StreamController<InboundBeaconEvent>.broadcast();
  final _packetCtrl = StreamController<InboundPacketEvent>.broadcast();
  final _peerCtrl = StreamController<int>.broadcast();
  final _gnssCtrl = StreamController<GeoDelta4>.broadcast();

  List<WireMeshPacket> get sentPackets =>
      sent.map(WireMeshPacket.decode).toList();

  void deliver(String fromPeer, Uint8List raw) =>
      _packetCtrl.add(InboundPacketEvent(peerId: fromPeer, rawPacket: raw));

  void deliverBeacon(String fromPeer, BeaconFrame frame) => _beaconCtrl
      .add(InboundBeaconEvent(peerId: fromPeer, frame: frame, rssi: -50));

  @override
  Stream<InboundBeaconEvent> get inboundBeacons => _beaconCtrl.stream;
  @override
  Stream<InboundPacketEvent> get inboundPackets => _packetCtrl.stream;
  @override
  Stream<int> get peerCountStream => _peerCtrl.stream;
  @override
  Stream<GeoDelta4> get gnssDeltaStream => _gnssCtrl.stream;
  @override
  bool get isNativeHardware => false;
  @override
  int get connectedPeerCount => 3;
  @override
  Future<bool> requestPermissions() async => true;
  @override
  Future<void> start({required String displayName}) async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> updateLocalBeacon(Uint8List frame) async => beacons.add(frame);
  @override
  Future<void> broadcastPacket(Uint8List bytes, {String? slot}) async => sent.add(bytes);
  @override
  Future<void> sendPacketToPeer(String peerId, Uint8List bytes, {String? slot}) async =>
      sent.add(bytes);
  @override
  void dispose() {
    _beaconCtrl.close();
    _packetCtrl.close();
    _peerCtrl.close();
    _gnssCtrl.close();
  }
}

class Phone {
  Phone(this.service, this.transport);
  final LocalMeshService service;
  final RecordingTransport transport;
}

Future<Phone> phone(Directory dir, String name, {bool sharedGroup = true}) async {
  final transport = RecordingTransport();
  final service = LocalMeshService(
    transport: transport,
    storeFactory: () async => SqliteMeshStore(
      factory: databaseFactoryFfi,
      dbPath: '${dir.path}/$name.db',
    ),
    autoTick: false,
    keyVault: KeyVault(MemorySecretStore()),
    // Test phones start in the same group; real installs get random keys.
    initialSquadKey: sharedGroup ? kDefaultSquadRootKey : null,
  );
  await service.initialize();
  return Phone(service, transport);
}

Uint8List hexBytes(String hex) => Uint8List.fromList([
      for (var i = 0; i < hex.length; i += 2)
        int.parse(hex.substring(i, i + 2), radix: 16),
    ]);

/// A position packet as another phone would send it.
Future<WireMeshPacket> positionPacket({
  required Uint8List squadKey,
  required Uint8List senderKeyId,
  required GeoDelta4 delta,
  int hopCount = 0,
  int? timestampSec,
}) async {
  final crypto = MeshCrypto();
  final stub = WireMeshPacket(
    type: PacketType.squadLocation,
    priority: QoSPriority.normalP2,
    ttl: 6 - hopCount,
    hopCount: hopCount,
    msgIdBytes: crypto.randomBytes(8),
    senderKeyId: senderKeyId,
    timestampSec: timestampSec ?? DateTime.now().millisecondsSinceEpoch ~/ 1000,
    geoHint: const GeoDelta4(dx: kGhostCoordSentinel, dy: kGhostCoordSentinel),
    payload: Uint8List(0),
  );
  final enc = await crypto.encryptSquadPayload(
    squadRootKey: squadKey,
    plaintext: WireCodec.encodePositionPlaintext(delta: delta, batteryPct: 70),
    aad: stub.aeadAad(),
  );
  return WireMeshPacket(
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
}

Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 60));

bool isHidden(GeoDelta4 d) =>
    d.dx == kGhostCoordSentinel && d.dy == kGhostCoordSentinel;

