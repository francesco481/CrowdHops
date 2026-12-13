import 'dart:io';
import 'dart:typed_data';

import 'package:crowdhops/backend/crypto/mesh_crypto.dart';
import 'package:crowdhops/backend/local_mesh_service.dart';
import 'package:crowdhops/backend/position_share.dart';
import 'package:crowdhops/backend/protocol/wire_codec.dart';
import 'package:crowdhops/backend/storage/local_store.dart';
import 'package:crowdhops/crypto/contact_code.dart';
import 'package:crowdhops/domain/geo.dart';
import 'package:crowdhops/domain/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/fake_mesh.dart';
void main() {
  sqfliteFfiInit();
  late Directory dir;
  const here = GeoDelta4(dx: 120, dy: -45);

  setUp(() => dir = Directory.systemTemp.createTempSync('crowdhops_loc_'));
  tearDown(() async {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    try {
      dir.deleteSync(recursive: true);
    } on FileSystemException {
      // SQLite may still hold the file on Windows; temp cleanup handles it.
    }
  });

  group('what leaves the phone', () {
    test('the Bluetooth beacon never carries coordinates', () async {
      final ana = await phone(dir, 'ana');
      ana.service.setMyDelta(here);
      ana.service.setBatteryPct(80);
      await settle();

      expect(ana.transport.beacons, isNotEmpty);
      for (final raw in ana.transport.beacons) {
        expect(BeaconFrame.decode(raw).isGhostLocation, isTrue);
      }
      ana.service.dispose();
    });

    test('the position goes out encrypted with the squad key only', () async {
      final ana = await phone(dir, 'ana');
      ana.service.setMyDelta(here);
      await ana.service.publishEncryptedPosition();

      // The router may hand the same packet to several neighbours.
      final loc = {
        for (final p in ana.transport.sentPackets)
          if (p.type == PacketType.squadLocation) p.msgIdHex: p,
      };
      expect(loc, hasLength(1));
      final p = loc.values.single;
      expect(isHidden(p.geoHint), isTrue, reason: 'header must not leak it');

      // Bytes on air do not contain the coordinates in clear.
      final raw = p.encode();
      final dxBytes = [(here.dx >> 8) & 0xFF, here.dx & 0xFF,
          (here.dy >> 8) & 0xFF, here.dy & 0xFF];
      var found = false;
      for (var i = 0; i + 4 <= raw.length; i++) {
        if (raw[i] == dxBytes[0] && raw[i + 1] == dxBytes[1] &&
            raw[i + 2] == dxBytes[2] && raw[i + 3] == dxBytes[3]) {
          found = true;
        }
      }
      expect(found, isFalse);

      final crypto = MeshCrypto();
      final withKey = await crypto.decryptSquadPayload(
          squadRootKey: kDefaultSquadRootKey,
          payload: p.payload,
          aad: p.aeadAad());
      expect(WireCodec.decodePositionPlaintext(withKey!)!.delta.dx, here.dx);
      expect(WireCodec.decodePositionPlaintext(withKey)!.delta.dy, here.dy);

      final stranger = await crypto.decryptSquadPayload(
          squadRootKey: crypto.randomBytes(32),
          payload: p.payload,
          aad: p.aeadAad());
      expect(stranger, isNull);
      ana.service.dispose();
    });

    test('chat message headers do not carry the position', () async {
      final ana = await phone(dir, 'ana');
      ana.service.setMyDelta(here);
      ana.service.sendMessage('group:squad-bp42', 'salut');
      await settle();

      final chats = ana.transport.sentPackets
          .where((p) => p.type == PacketType.squadChat);
      expect(chats, isNotEmpty);
      expect(chats.every((p) => isHidden(p.geoHint)), isTrue);
      ana.service.dispose();
    });

    test('ghost mode sends no position at all', () async {
      final ana = await phone(dir, 'ana');
      ana.service.toggleGhostMode();
      await settle();
      await ana.service.publishEncryptedPosition();
      expect(
        ana.transport.sentPackets.where((p) => p.type == PacketType.squadLocation),
        isEmpty,
      );
      ana.service.dispose();
    });
  });

  group('what a friend sees', () {
    test('a friend gets the position, end to end between two phones',
        () async {
      final ana = await phone(dir, 'ana');
      final bob = await phone(dir, 'bob');
      final r = await bob.service.addFriendFromCode(await ana.service.myContactCode());

      ana.service.setMyDelta(here);
      await ana.service.publishEncryptedPosition();
      final packet = ana.transport.sentPackets
          .lastWhere((p) => p.type == PacketType.squadLocation);
      bob.transport.deliver('ble-neighbour', packet.encode());
      await settle();

      final anaOnBob =
          bob.service.snapshot.friends.firstWhere((f) => f.id == r.friendId);
      expect(anaOnBob.delta.dx, here.dx);
      expect(anaOnBob.delta.dy, here.dy);
      // Nothing about Ana appears in Bob's chat.
      expect(bob.service.snapshot.messages.any((m) => m.senderId == 'ble-neighbour'),
          isFalse);
      ana.service.dispose();
      bob.service.dispose();
    });

    test('a friend relaying someone else\'s position is not moved', () async {
      final ana = await phone(dir, 'ana');
      final carol = await phone(dir, 'carol');
      final bob = await phone(dir, 'bob');
      final rAna = await bob.service.addFriendFromCode(await ana.service.myContactCode());
      final rCarol =
          await bob.service.addFriendFromCode(await carol.service.myContactCode());
      final carolBefore = bob.service.snapshot.friends
          .firstWhere((f) => f.id == rCarol.friendId)
          .delta;

      final anaKey = (await ContactCode.parse(await ana.service.myContactCode()))
          .identity
          .keyId;
      final relayed = await positionPacket(
        squadKey: kDefaultSquadRootKey,
        senderKeyId: anaKey,
        delta: here,
        hopCount: 1,
      );
      // Carol's phone hands Bob a packet that Ana sent.
      bob.transport.deliver(rCarol.friendId, relayed.encode());
      await settle();

      final friends = bob.service.snapshot.friends;
      expect(friends.firstWhere((f) => f.id == rAna.friendId).delta.dx, here.dx);
      final carolAfter = friends.firstWhere((f) => f.id == rCarol.friendId).delta;
      expect(carolAfter.dx, carolBefore.dx);
      expect(carolAfter.dy, carolBefore.dy);
      ana.service.dispose();
      carol.service.dispose();
      bob.service.dispose();
    });

    test('wrong squad key, strangers and old positions change nothing',
        () async {
      final ana = await phone(dir, 'ana');
      final bob = await phone(dir, 'bob');
      final r = await bob.service.addFriendFromCode(await ana.service.myContactCode());
      final anaKey = hexBytes(r.friendId.substring(2));
      Future<GeoDelta4> anaOnBob() async {
        await settle();
        return bob.service.snapshot.friends.firstWhere((f) => f.id == r.friendId).delta;
      }

      final start = await anaOnBob();
      final crypto = MeshCrypto();

      // Encrypted with another group's key: unreadable, ignored.
      bob.transport.deliver('x', (await positionPacket(
        squadKey: crypto.randomBytes(32),
        senderKeyId: anaKey,
        delta: here,
      )).encode());
      expect((await anaOnBob()).dx, start.dx);

      // A squad member Bob never added as a friend: not shown.
      final friendsBefore = bob.service.snapshot.friends.length;
      bob.transport.deliver('x', (await positionPacket(
        squadKey: kDefaultSquadRootKey,
        senderKeyId: crypto.randomBytes(4),
        delta: here,
      )).encode());
      await settle();
      expect(bob.service.snapshot.friends.length, friendsBefore);

      // Newer position applies; an older one arriving late does not.
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      bob.transport.deliver('x', (await positionPacket(
        squadKey: kDefaultSquadRootKey,
        senderKeyId: anaKey,
        delta: here,
        timestampSec: now,
      )).encode());
      expect((await anaOnBob()).dx, here.dx);
      bob.transport.deliver('x', (await positionPacket(
        squadKey: kDefaultSquadRootKey,
        senderKeyId: anaKey,
        delta: const GeoDelta4(dx: -900, dy: 900),
        timestampSec: now - 60,
      )).encode());
      expect((await anaOnBob()).dx, here.dx);
      ana.service.dispose();
      bob.service.dispose();
    });

    test('coordinates in a beacon are ignored (beacons can be faked)',
        () async {
      final ana = await phone(dir, 'ana');
      final bob = await phone(dir, 'bob');
      final r = await bob.service.addFriendFromCode(await ana.service.myContactCode());
      final before =
          bob.service.snapshot.friends.firstWhere((f) => f.id == r.friendId).delta;

      bob.transport.deliverBeacon(
        r.friendId,
        BeaconFrame(
          isSos: false,
          isLostPhone: false,
          isRelayEligible: true,
          flashSyncActive: false,
          isCharging: false,
          batteryBucket: 5,
          zoneId: 1,
          ephemeralNodeId: Uint8List(4),
          geoDelta: const GeoDelta4(dx: 3000, dy: 3000),
          neighborCount: 1,
          flashColorHue: 0,
          squadTag: Uint8List(6),
        ),
      );
      await settle();
      final after =
          bob.service.snapshot.friends.firstWhere((f) => f.id == r.friendId).delta;
      expect(after.dx, before.dx);
      expect(after.dy, before.dy);
      ana.service.dispose();
      bob.service.dispose();
    });
  });

  test('position plaintext format round-trips and rejects other payloads', () {
    final plain = WireCodec.encodePositionPlaintext(
        delta: here, batteryPct: 64, needsHelp: true);
    final pos = WireCodec.decodePositionPlaintext(plain)!;
    expect(pos.delta.dx, here.dx);
    expect(pos.delta.dy, here.dy);
    expect(pos.batteryPct, 64);
    expect(pos.needsHelp, isTrue);

    final chat = WireCodec.encodeSquadPlaintext(
        conversationId: 'group:x', subtype: 0, text: 'hi');
    expect(WireCodec.decodePositionPlaintext(chat), isNull);
  });

  group('position change throttle', () {
    test('skips idle chatter until 60s heartbeat and sends on >3m move after 10s',
        () {
      final throttle = PositionShareThrottle();
      final t0 = DateTime(2026, 7, 10, 22, 0, 0);
      const p0 = GeoDelta4(dx: 100, dy: 200);

      expect(throttle.shouldSend(p0, t0), isTrue);
      throttle.markSent(p0, t0);

      // Standing still after 10s or 30s does NOT send.
      expect(throttle.shouldSend(p0, t0.add(const Duration(seconds: 10))), isFalse);
      expect(throttle.shouldSend(p0, t0.add(const Duration(seconds: 30))), isFalse);

      // Small move / jitter (<= 3m exact) stays quiet.
      const atBoundary = GeoDelta4(dx: 103, dy: 200); // 3.0m
      expect(
        throttle.shouldSend(atBoundary, t0.add(const Duration(seconds: 25))),
        isFalse,
      );

      // Real movement (> 3m) still respects the 10s cooldown.
      const moved = GeoDelta4(dx: 104, dy: 200); // 4.0m
      expect(throttle.shouldSend(moved, t0.add(const Duration(seconds: 5))), isFalse);
      expect(throttle.shouldSend(moved, t0.add(const Duration(seconds: 10))), isTrue);
      throttle.markSent(moved, t0.add(const Duration(seconds: 10)));

      // Standing still at the new position fires heartbeat only at 60s.
      expect(throttle.shouldSend(moved, t0.add(const Duration(seconds: 69))), isFalse);
      expect(throttle.shouldSend(moved, t0.add(const Duration(seconds: 70))), isTrue);

      throttle.reset();
      expect(throttle.shouldSend(moved, t0.add(const Duration(seconds: 11))), isTrue);
    });

    test('LocalMeshService stays silent while stationary and sends on >3m move',
        () async {
      var now = DateTime(2026, 7, 10, 22, 0, 0);
      final transport = RecordingTransport();
      final service = LocalMeshService(
        transport: transport,
        storeFactory: () async => InMemoryMeshStore(),
        autoTick: true,
        positionInterval: const Duration(milliseconds: 25),
        positionThrottle: PositionShareThrottle(
          minInterval: const Duration(seconds: 10),
          heartbeat: const Duration(seconds: 60),
          minMoveMeters: 3,
        ),
        clock: () => now,
      );
      await service.initialize();
      // A position goes out only once the phone knows where it is.
      service.setMyDelta(const GeoDelta4(dx: 0, dy: 0));
      await settle();

      int distinctPositions() => transport.sentPackets
          .where((p) => p.type == PacketType.squadLocation)
          .map((p) => p.msgIdHex)
          .toSet()
          .length;

      expect(distinctPositions(), 1);

      // Even after multiple timer ticks while stationary (<60s), zero extra packets leave.
      now = now.add(const Duration(seconds: 35));
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(distinctPositions(), 1);

      // Moving >3m after >=10s triggers an immediate broadcast via setMyDelta.
      service.setMyDelta(const GeoDelta4(dx: 4, dy: 0));
      await settle();
      expect(distinctPositions(), 2);

      // Standing still for 60s sends the keepalive heartbeat.
      now = now.add(const Duration(seconds: 60));
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(distinctPositions(), 3);

      service.dispose();
    });

    test(
        'friend retains last known location after sender stops signaling or closes app, even across restart',
        () async {
      final ana = await phone(dir, 'ana_last');
      final bob = await phone(dir, 'bob_last');

      final relay = await bob.service.addFriendFromCode(await ana.service.myContactCode());
      ana.service.setMyDelta(const GeoDelta4(dx: 245, dy: -130));
      // App enters background / low battery -> flushes last known position immediately.
      await ana.service.flushLastKnownLocation();
      await settle();

      for (final raw in ana.transport.sent) {
        bob.transport.deliver(relay.friendId, raw);
      }
      await settle();

      // Ana closes app / phone dies (disposed, no more signals ever sent).
      ana.service.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final bobFriendBeforeRestart =
          bob.service.snapshot.friends.firstWhere((f) => f.id == relay.friendId);
      expect(bobFriendBeforeRestart.delta.dx, 245);
      expect(bobFriendBeforeRestart.delta.dy, -130);
      bob.service.dispose();

      // Even if Bob restarts his app, SQLite keeps Ana's last known position.
      final bobRestarted = await phone(dir, 'bob_last');
      final bobFriendAfterRestart = bobRestarted.service.snapshot.friends
          .firstWhere((f) => f.id == relay.friendId);
      expect(bobFriendAfterRestart.delta.dx, 245);
      expect(bobFriendAfterRestart.delta.dy, -130);
      bobRestarted.service.dispose();
    });

    test(
        'enabling ghost mode wipes even the last known location on friend phone and SQLite',
        () async {
      final ana = await phone(dir, 'ana_ghost_wipe');
      final bob = await phone(dir, 'bob_ghost_wipe');

      final relay =
          await bob.service.addFriendFromCode(await ana.service.myContactCode());
      await ana.service.addFriendFromCode(await bob.service.myContactCode());

      ana.service.setMyDelta(const GeoDelta4(dx: 310, dy: -185));
      await ana.service.flushLastKnownLocation();
      await settle();

      for (final raw in ana.transport.sent) {
        bob.transport.deliver(relay.friendId, raw);
      }
      ana.transport.sent.clear();
      await settle();

      final visible =
          bob.service.snapshot.friends.firstWhere((f) => f.id == relay.friendId);
      expect(visible.delta.dx, 310);
      expect(visible.delta.dy, -185);
      expect(visible.positionUpdatedAt, isNotNull);
      expect(visible.isGhost, isFalse);

      // Ana switches ON Ghost Mode: her outgoing wipe packet contains zeroed
      // coordinates and immediately erases her last location on Bob's phone.
      ana.service.toggleGhostMode();
      await settle();
      expect(ana.transport.sent, isNotEmpty);
      for (final raw in ana.transport.sent) {
        bob.transport.deliver(relay.friendId, raw);
      }
      await settle();

      final wiped =
          bob.service.snapshot.friends.firstWhere((f) => f.id == relay.friendId);
      expect(wiped.isGhost, isTrue);
      expect(wiped.positionUpdatedAt, isNull);
      expect(wiped.delta.dx, 0);
      expect(wiped.delta.dy, 0);

      ana.service.dispose();
      bob.service.dispose();

      // Restarting Bob's app from SQLite must NOT bring back Ana's old location.
      final bobRestarted = await phone(dir, 'bob_ghost_wipe');
      final afterRestart = bobRestarted.service.snapshot.friends
          .firstWhere((f) => f.id == relay.friendId);
      expect(afterRestart.isGhost, isTrue);
      expect(afterRestart.positionUpdatedAt, isNull);
      expect(afterRestart.delta.dx, 0);
      expect(afterRestart.delta.dy, 0);
      bobRestarted.service.dispose();
    });

    test(
        'Smart Meeting includes only participants with active non-Ghost locations',
        () async {
      final ana = await phone(dir, 'ana_sm');
      final snap = ana.service.snapshot;
      final now = DateTime.now();

      final activeAlex = snap.friends.first.copyWith(
        delta: const GeoDelta4(dx: 40, dy: 20),
        positionUpdatedAt: now,
        isGhost: false,
      );
      final ghostMara = snap.friends[1].copyWith(
        delta: const GeoDelta4(dx: 900, dy: -900),
        positionUpdatedAt: now,
        isGhost: true,
      );
      final noFixVlad = snap.friends[2].copyWith(
        delta: const GeoDelta4(dx: -800, dy: 800),
        clearPositionUpdatedAt: true,
        isGhost: false,
      );

      final recs = computeSmartMeetings(
        snap.me,
        [activeAlex, ghostMara, noFixVlad],
        snap.zones,
        requireActiveFix: true,
      );
      expect(recs, isNotEmpty);
      for (final rec in recs) {
        expect(rec.memberDistances.containsKey(activeAlex.name), isTrue);
        expect(rec.memberDistances.containsKey(ghostMara.name), isFalse);
        expect(rec.memberDistances.containsKey(noFixVlad.name), isFalse);
      }

      // If everyone (including me) is in Ghost Mode, no distances are leaked.
      final noneActive = computeSmartMeetings(
        snap.me.copyWith(ghostMode: true),
        [ghostMara, noFixVlad],
        snap.zones,
        requireActiveFix: true,
      );
      expect(noneActive, isEmpty);
      ana.service.dispose();
    });
  });
}
