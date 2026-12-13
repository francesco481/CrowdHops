import 'dart:async';
import 'dart:typed_data';
import 'package:crowdhops/backend/crypto/mesh_crypto.dart';
import 'package:crowdhops/backend/local_mesh_service.dart';
import 'package:crowdhops/backend/protocol/wire_codec.dart';
import 'package:crowdhops/backend/storage/local_store.dart';
import 'package:crowdhops/backend/transport/mesh_transport.dart';
import 'package:crowdhops/crypto/key_vault.dart';
import 'package:crowdhops/domain/models.dart';
import 'support/demo_service.dart';
import 'package:crowdhops/ui/screens/map_screen.dart';
import 'package:crowdhops/ui/theme/crowdhops_theme.dart';
import 'package:crowdhops/ui/widgets/profile_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _TestBeaconTransport implements MeshTransport {
  @override
  ({bool saved, int custody})? packetProgress(String msgIdHex) => null;

  final _beaconCtrl = StreamController<InboundBeaconEvent>.broadcast();
  final _packetCtrl = StreamController<InboundPacketEvent>.broadcast();
  final _peerCountCtrl = StreamController<int>.broadcast();
  final _gnssCtrl = StreamController<GeoDelta4>.broadcast();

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
  int get connectedPeerCount => 0;

  @override
  Future<bool> requestPermissions() async => true;
  @override
  Future<void> start({required String displayName}) async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> updateLocalBeacon(Uint8List beaconFrame18) async {}
  @override
  Future<void> broadcastPacket(Uint8List packetBytes, {String? slot}) async {}
  @override
  Future<void> sendPacketToPeer(String peerId, Uint8List packetBytes, {String? slot}) async {}

  void emitBeacon(String peerId, BeaconFrame frame, {int rssi = -68}) {
    _beaconCtrl.add(InboundBeaconEvent(peerId: peerId, frame: frame, rssi: rssi));
  }

  void emitPeerCount(int count) {
    _peerCountCtrl.add(count);
  }

  @override
  void dispose() {
    _beaconCtrl.close();
    _packetCtrl.close();
    _peerCountCtrl.close();
    _gnssCtrl.close();
  }
}

void main() {
  sqfliteFfiInit();

  test('Fresh install starts with zero seeded zone densities and zero BLE peers', () async {
    final transport = _TestBeaconTransport();
    final service = LocalMeshService(
      transport: transport,
      storeFactory: () async => SqliteMeshStore(
        factory: databaseFactoryFfi,
        dbPath: inMemoryDatabasePath,
      ),
      keyVault: KeyVault(MemorySecretStore()),
      autoTick: false,
      requireOnboarding: true,
    );
    await service.initialize();

    expect(service.snapshot.telemetry.activeBlePeers, 0);
    for (final z in service.snapshot.zones) {
      expect(z.neighborDensity, 0, reason: '${z.name} should start empty');
    }
    expect(buildHeatmapCrowdNodes(service.snapshot.zones), isEmpty);

    service.dispose();
  });

  test('Non-friend mesh beacons update zone crowd density and expire after 5 minutes', () async {
    var now = DateTime(2026, 8, 1, 22, 0, 0);
    final transport = _TestBeaconTransport();
    final crypto = MeshCrypto();
    final service = LocalMeshService(
      crypto: crypto,
      transport: transport,
      storeFactory: () async => SqliteMeshStore(
        factory: databaseFactoryFfi,
        dbPath: inMemoryDatabasePath,
      ),
      keyVault: KeyVault(MemorySecretStore()),
      autoTick: false,
      requireOnboarding: true,
      clock: () => now,
    );
    await service.initialize();

    // Stranger (not in friends) broadcasts a beacon from Essence Stage (zone 2)
    // reporting 24 nearby BLE peers.
    transport.emitBeacon(
      'stranger-peer-99',
      BeaconFrame(
        isSos: false,
        isLostPhone: false,
        isRelayEligible: true,
        flashSyncActive: false,
        isCharging: false,
        batteryBucket: 5,
        zoneId: 2,
        ephemeralNodeId: Uint8List.fromList([1, 2, 3, 4]),
        geoDelta: const GeoDelta4(dx: kGhostCoordSentinel, dy: kGhostCoordSentinel),
        neighborCount: 24,
        flashColorHue: 0,
        squadTag: Uint8List.fromList([5, 6, 7, 8, 9, 10]),
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));

    final essence = service.snapshot.zones.firstWhere((z) => z.id == 2);
    final mainStage = service.snapshot.zones.firstWhere((z) => z.id == 1);
    expect(essence.neighborDensity, 25);
    expect(mainStage.neighborDensity, 0);

    // 6 minutes later with no new beacons, a peer count refresh expires the old observation.
    now = now.add(const Duration(minutes: 6));
    transport.emitPeerCount(0);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(service.snapshot.zones.firstWhere((z) => z.id == 2).neighborDensity, 0);

    service.dispose();
  });

  test('Heatmap enforces minimum zone threshold and relative global peak scaling', () {
    const baseZone = FestivalZone(
      id: 1,
      name: 'Main Stage',
      kind: ZoneKind.stage,
      delta: GeoDelta4(dx: -100, dy: -60),
      neighborDensity: 2,
      estimatedWaitMin: 0,
      hypeVotes: 0,
      crowdedVotes: 0,
      hasAnchorBeacon: true,
    );

    // 1 friend / tiny group below threshold produces zero heatmap nodes (no corridor blobs).
    expect(
      buildHeatmapCrowdNodes([
        baseZone.copyWith(neighborDensity: 2),
        baseZone.copyWith(id: 2, delta: const GeoDelta4(dx: 100, dy: 80), neighborDensity: 9),
      ]),
      isEmpty,
    );

    // Zone just above threshold (12) uses the peak floor so it stays cool blue, not red.
    final smallNodes = buildHeatmapCrowdNodes([
      baseZone.copyWith(neighborDensity: 12),
      baseZone.copyWith(id: 2, delta: const GeoDelta4(dx: 100, dy: 80), neighborDensity: 1),
    ]);
    expect(smallNodes.length, 4); // only the 1 active zone, no empty-zone nodes
    final smallPeak = computeHeatmapGlobalPeak(smallNodes);
    expect(smallPeak, kHeatmapPeakFloor);

    // When a huge crowd (400) exists alongside a smaller crowd (40), peak scales relatively.
    final mixedNodes = buildHeatmapCrowdNodes([
      baseZone.copyWith(neighborDensity: 400),
      baseZone.copyWith(id: 2, delta: const GeoDelta4(dx: 100, dy: 80), neighborDensity: 40),
    ]);
    final mixedPeak = computeHeatmapGlobalPeak(mixedNodes);
    expect(mixedPeak, greaterThan(400));
  });

  testWidgets('ProfileSheet shows clean muted rename notice without red border box',
      (tester) async {
    final service = demoService();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProfileSheet(service: service),
        ),
      ),
    );

    expect(
      find.text(
        'Dacă îți schimbi numele, vei fi șters de peste tot (prieteni, grupuri și istoricul local).',
      ),
      findsOneWidget,
    );

    // No red-bordered warning box or disconnect chip clutter in the profile form.
    final redBoxes = find.byWidgetPredicate((w) {
      if (w is! Container) return false;
      final dec = w.decoration;
      if (dec is! BoxDecoration) return false;
      final border = dec.border;
      if (border is! Border) return false;
      return border.top.color.toARGB32() ==
          CrowdHopsColors.red.withValues(alpha: 0.35).toARGB32();
    });
    expect(redBoxes, findsNothing);

    service.dispose();
  });
}
