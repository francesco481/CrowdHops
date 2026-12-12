// The mesh v1 transport alone: what it reports and how it recovers when it
// cannot start. One transport per test, because the status is app-wide.
import 'package:crowdhops/backend/transport/mesh_v1_status.dart';
import 'package:crowdhops/backend/transport/mesh_v1_transport.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_mesh_v1.dart';

Future<void> settle([int ms = 350]) => Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  group('start-up problems fix themselves', () {
    late MemoryAir lonely;
    late MemoryPhone p;

    setUp(() {
      lonely = MemoryAir();
      p = lonely.addPhone('solo');
    });
    tearDown(() => lonely.dispose());

    test('no permission at first: the mesh starts once it is granted', () async {
      var granted = false;
      final t = p.transport(
        askPermissions: () async => false, // the user closed the dialog
        hasPermissions: () async => granted,
      );
      addTearDown(t.dispose);
      await t.start(displayName: 'solo');
      await settle(200);
      expect(t.node, isNull);
      expect(meshV1Status.value.phase, MeshV1Phase.noPermission);

      granted = true; // allowed later, in Settings
      await settle(400);
      expect(t.node, isNotNull);
      expect(meshV1Status.value.phase, MeshV1Phase.searching);
    });

    test('Bluetooth off at first: the radio is started again until it is on', () async {
      p.radio = 'off';
      final t = p.transport();
      addTearDown(t.dispose);
      await t.start(displayName: 'solo');
      await settle(100);
      expect(meshV1Status.value.phase, MeshV1Phase.bluetoothOff);
      final startsWhileOff = p.starts;

      await settle(400);
      expect(p.starts, greaterThan(startsWhileOff), reason: 'it keeps trying');

      p.radio = 'on';
      await settle(200);
      expect(meshV1Status.value.phase, MeshV1Phase.searching);
    });

    test('a failed start is reported and tried again', () async {
      var fail = true;
      final t = MeshV1Transport(
        openNode: (hooks) async {
          if (fail) throw StateError('disc plin');
          return p.open(hooks);
        },
        links: (_) => p,
        pollEvery: const Duration(milliseconds: 40),
        retryEvery: const Duration(milliseconds: 120),
      );
      addTearDown(t.dispose);
      await t.start(displayName: 'solo');
      await settle(100);
      expect(meshV1Status.value.phase, MeshV1Phase.failed);
      expect(meshV1Status.value.error, contains('disc plin'));

      fail = false;
      await settle(400);
      expect(t.node, isNotNull);
      expect(meshV1Status.value.error, isNull);
    });
  });

  test('two linked phones report each other and count what flows', () async {
    final air = MemoryAir();
    addTearDown(air.dispose);
    final a = air.addPhone('a'), b = air.addPhone('b');
    final ta = a.transport(), tb = b.transport();
    addTearDown(ta.dispose);
    addTearDown(tb.dispose);
    await tb.start(displayName: 'b');
    await ta.start(displayName: 'a'); // the last one started owns the status
    air.link(a, b);
    await settle(400);

    expect(ta.connectedPeerCount, 1);
    expect(tb.connectedPeerCount, 1);
    expect(meshV1Status.value.phase, MeshV1Phase.connected);
    expect(meshV1Status.value.peers, 1);
  });
}
