import 'dart:async';
import 'dart:typed_data';

import 'package:crowdhops/backend/protocol/wire_codec.dart';
import 'package:crowdhops/backend/transport/ditto_mesh_transport.dart';
import 'package:crowdhops/backend/transport/mesh_transport.dart';
import 'package:crowdhops/domain/models.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_ditto_mesh.dart';

Uint8List packet(int id, {String payload = 'x'}) => WireMeshPacket(
      type: PacketType.squadChat,
      priority: QoSPriority.normalP2,
      ttl: 6,
      hopCount: 0,
      msgIdBytes: Uint8List.fromList([0, 0, 0, 0, 0, 0, 0, id]),
      senderKeyId: Uint8List.fromList([1, 2, 3, 4]),
      timestampSec: 1000,
      geoHint: const GeoDelta4(dx: kGhostCoordSentinel, dy: kGhostCoordSentinel),
      payload: Uint8List.fromList(payload.codeUnits),
    ).encode();

Uint8List beacon(int id, {int neighbors = 0}) => BeaconFrame(
      isSos: false,
      isLostPhone: false,
      isRelayEligible: true,
      flashSyncActive: false,
      isCharging: false,
      batteryBucket: 5,
      zoneId: 3,
      ephemeralNodeId: Uint8List.fromList([0xAA, 0, 0, id]),
      geoDelta: const GeoDelta4(dx: kGhostCoordSentinel, dy: kGhostCoordSentinel),
      neighborCount: neighbors,
      flashColorHue: 10,
      squadTag: Uint8List(6),
    ).encode();

Future<void> settle([int ms = 20]) => Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  late FakeMesh mesh;
  late FakePhone a, b, c;
  late DittoMeshTransport ta, tb, tc;
  final got = <String, List<InboundPacketEvent>>{};
  final subs = <StreamSubscription<dynamic>>[];

  setUp(() async {
    mesh = FakeMesh();
    a = mesh.addPhone('a');
    b = mesh.addPhone('b');
    c = mesh.addPhone('c');
    ta = a.transport();
    tb = b.transport();
    tc = c.transport();
    got
      ..clear()
      ..addAll({'a': [], 'b': [], 'c': []});
    subs.add(ta.inboundPackets.listen(got['a']!.add));
    subs.add(tb.inboundPackets.listen(got['b']!.add));
    subs.add(tc.inboundPackets.listen(got['c']!.add));
    for (final t in [ta, tb, tc]) {
      await t.start(displayName: 'test');
    }
  });

  tearDown(() async {
    for (final s in subs) {
      await s.cancel();
    }
    subs.clear();
    for (final t in [ta, tb, tc]) {
      t.dispose();
    }
  });

  test('a packet reaches a linked phone once and never comes back', () async {
    mesh.link(a, b);
    await ta.broadcastPacket(packet(1));
    await settle();

    expect(got['b']!.length, 1);
    expect(got['b']!.single.rawPacket, packet(1));
    expect(got['a'], isEmpty, reason: 'own write must not be delivered');
    expect(got['c'], isEmpty, reason: 'c is not linked');
  });

  test('the store relays A to C through B; forwarding again adds nothing', () async {
    mesh.link(a, b);
    mesh.link(b, c);
    await ta.broadcastPacket(packet(2));
    await settle();
    expect(got['c']!.length, 1);

    // The router asks every receiver to forward what it got.
    await tb.broadcastPacket(got['b']!.single.rawPacket);
    await tc.sendPacketToPeer('ditto', got['c']!.single.rawPacket);
    await settle();

    expect(a.docs(DittoMeshTransport.packetCollection).length, 1);
    expect(got['a'], isEmpty);
    expect(got['b']!.length, 1);
    expect(got['c']!.length, 1);
  });

  test('a phone that connects later gets the stored packet', () async {
    mesh.link(a, b);
    await ta.broadcastPacket(packet(3));
    mesh.unlink(a, b);
    await settle();
    expect(got['c'], isEmpty);

    mesh.link(b, c); // A is gone; B carries the packet to C
    await settle();
    expect(got['c']!.length, 1);
  });

  test('a slot keeps one document and delivers each new version', () async {
    mesh.link(a, b);
    await ta.broadcastPacket(packet(4, payload: 'here'), slot: 'pos-1');
    await ta.broadcastPacket(packet(5, payload: 'there'), slot: 'pos-1');
    await settle();

    expect(a.docs(DittoMeshTransport.packetCollection).length, 1);
    expect(b.docs(DittoMeshTransport.packetCollection).length, 1);
    expect(got['b']!.map((e) => e.rawPacket), [
      packet(4, payload: 'here'),
      packet(5, payload: 'there'),
    ]);
  });

  test('packets sent before the store is up are written when it starts', () async {
    a.setOnline(false);
    mesh.link(a, b);
    await ta.broadcastPacket(packet(6));
    await settle();
    expect(got['b'], isEmpty);
    expect(ta.connectedPeerCount, 0);

    a.setOnline(true);
    await settle();
    expect(got['b']!.length, 1);
    expect(ta.connectedPeerCount, 1);
  });

  test('peer count follows the links', () async {
    final counts = <int>[];
    subs.add(ta.peerCountStream.listen(counts.add));
    mesh.link(a, b);
    mesh.link(b, c);
    mesh.unlink(a, b);
    await settle();
    expect(counts, [1, 2, 0]);
  });

  test('beacons: latest wins, writes are spaced, own beacon is not inbound', () async {
    final seenByB = <InboundBeaconEvent>[];
    final seenByA = <InboundBeaconEvent>[];
    subs.add(tb.inboundBeacons.listen(seenByB.add));
    subs.add(ta.inboundBeacons.listen(seenByA.add));
    mesh.link(a, b);

    await ta.updateLocalBeacon(beacon(1, neighbors: 1));
    await ta.updateLocalBeacon(beacon(1, neighbors: 2));
    await ta.updateLocalBeacon(beacon(1, neighbors: 3));
    await settle(5);
    expect(seenByB.map((e) => e.frame.neighborCount), [1],
        reason: 'the 2nd and 3rd wait for the interval');

    await settle(80);
    expect(seenByB.map((e) => e.frame.neighborCount), [1, 3]);
    expect(a.docs(DittoMeshTransport.beaconCollection).length, 1);
    expect(seenByB.last.peerId, 'ditto:aa000001');
    expect(seenByA, isEmpty);
  });

  test('malformed and stale documents are ignored', () async {
    final beacons = <InboundBeaconEvent>[];
    subs.add(tb.inboundBeacons.listen(beacons.add));
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;

    b.inject(DittoMeshTransport.packetCollection,
        MeshDoc(id: 'junk', bytes: Uint8List.fromList([1, 2, 3]), unixSec: now));
    b.inject(DittoMeshTransport.beaconCollection,
        MeshDoc(id: 'short', bytes: Uint8List(5), unixSec: now));
    b.inject(
        DittoMeshTransport.beaconCollection,
        MeshDoc(
            id: 'old',
            bytes: beacon(9),
            unixSec: now - DittoMeshTransport.beaconWindow.inSeconds - 60));
    b.inject(DittoMeshTransport.packetCollection,
        MeshDoc(id: 'good', bytes: packet(7), unixSec: now));
    await settle();

    expect(beacons, isEmpty);
    expect(got['b']!.single.rawPacket, packet(7));
  });
}
