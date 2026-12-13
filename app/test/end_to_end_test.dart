// The whole app on three phones (service, encryption, router, local store),
// joined by the team's own mesh protocol (docs/protocol/mesh-v1.md). The
// protocol cores are linked in memory in place of Bluetooth; everything above
// them is the real code. No simulator, no shared keys.
import 'dart:convert';
import 'dart:typed_data';

import 'package:crowdhops/backend/live_tuning.dart';
import 'package:crowdhops/backend/local_mesh_service.dart';
import 'package:crowdhops/backend/position_share.dart';
import 'package:crowdhops/backend/protocol/wire_codec.dart';
import 'package:crowdhops/backend/routing/mesh_router.dart';
import 'package:crowdhops/backend/storage/local_store.dart';
import 'package:crowdhops/crypto/key_vault.dart';
import 'package:crowdhops/domain/models.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_mesh_v1.dart';

Future<void> settle([int ms = 350]) => Future<void>.delayed(Duration(milliseconds: ms));

bool containsBytes(List<int> haystack, List<int> needle) {
  outer:
  for (var i = 0; i + needle.length <= haystack.length; i++) {
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) continue outer;
    }
    return true;
  }
  return false;
}

void main() {
  late MemoryAir air;
  late MemoryPhone pa, pb, pc;
  late LocalMeshService alice, bob, carol;
  late InMemoryMeshStore aliceStore;

  LocalMeshService phone(MemoryPhone p) => LocalMeshService(
        transport: p.transport(),
        storeFactory: () async => p == pa ? aliceStore : InMemoryMeshStore(),
        autoTick: false,
        positionThrottle:
            PositionShareThrottle(minInterval: Duration.zero, minMoveMeters: 0),
        router: liveRouter(),
      );

  List<MeshMessage> texts(LocalMeshService s, String text) =>
      s.snapshot.messages.where((m) => m.text == text).toList();

  setUp(() async {
    air = MemoryAir();
    pa = air.addPhone('a');
    pb = air.addPhone('b');
    pc = air.addPhone('c');
    aliceStore = InMemoryMeshStore();
    alice = phone(pa);
    bob = phone(pb);
    carol = phone(pc);
    await Future.wait([alice.initialize(), bob.initialize(), carol.initialize()]);
    alice.updateProfile(firstName: 'Alice', lastName: 'Test');
    bob.updateProfile(firstName: 'Bob', lastName: 'Test');
    carol.updateProfile(firstName: 'Carol', lastName: 'Test');
    await settle(300);
  });

  tearDown(() {
    alice.dispose();
    bob.dispose();
    carol.dispose();
    air.dispose();
  });

  test('direct message: the friend reads it through a stranger, who cannot', () async {
    // Alice and Bob are never linked: Carol carries the packet.
    air.link(pa, pc);
    air.link(pc, pb);
    await settle();
    final toBob = await alice.addFriendFromCode(await bob.myContactCode());
    final toAlice = await bob.addFriendFromCode(await alice.myContactCode());
    await settle();

    alice.sendMessage('dm:${toBob.friendId}', 'unde esti?');
    await settle(600);

    expect(texts(bob, 'unde esti?').single.conversationId, 'dm:${toAlice.friendId}');
    expect(texts(carol, 'unde esti?'), isEmpty);
    expect(containsBytes(pc.allBytes, utf8.encode('unde esti?')), isFalse);
  });

  test('group by QR invite: both directions, in the right conversation', () async {
    air.link(pa, pb);
    await settle();
    final groupId = alice.createGroup('Cort 7');
    final joined = await bob.joinGroupFromCode(await alice.groupInviteCode(groupId));
    await settle();

    alice.sendMessage(groupId, 'ne vedem la scena mare');
    await settle(500);
    expect(texts(bob, 'ne vedem la scena mare').single.conversationId,
        joined.conversationId);

    bob.sendMessage(joined.conversationId, 'vin in 5 minute');
    await settle(500);
    expect(texts(alice, 'vin in 5 minute').single.conversationId, groupId);
  });

  test('a message sent with nobody around arrives when a phone shows up', () async {
    final toBob = await alice.addFriendFromCode(await bob.myContactCode());
    final toAlice = await bob.addFriendFromCode(await alice.myContactCode());
    await settle();
    alice.sendMessage('dm:${toBob.friendId}', 'te astept la intrare');
    await settle();
    expect(texts(bob, 'te astept la intrare'), isEmpty);

    air.link(pa, pb);
    await settle(900);
    expect(texts(bob, 'te astept la intrare').single.conversationId,
        'dm:${toAlice.friendId}');
  });

  test('position: a friend sees it through a stranger; moving adds no events', () async {
    air.link(pa, pc);
    air.link(pc, pb);
    await settle();
    await alice.addFriendFromCode(await bob.myContactCode());
    final toAlice = await bob.addFriendFromCode(await alice.myContactCode());
    alice.setMyDelta(const GeoDelta4(dx: 5, dy: 5));
    await settle(600);
    final before = pb.storedEvents;

    for (var i = 1; i <= 5; i++) {
      alice.setMyDelta(GeoDelta4(dx: i * 20, dy: -7));
      await settle(150);
    }
    await settle(500);

    final onBobsMap =
        bob.snapshot.friends.singleWhere((f) => f.id == toAlice.friendId);
    expect(onBobsMap.delta.dx, 100);
    expect(onBobsMap.delta.dy, -7);
    expect(onBobsMap.positionUpdatedAt, isNotNull);
    expect(pb.storedEvents, before,
        reason: 'each position replaces the previous one at every hop');
    expect(
        carol.snapshot.friends.any((f) => f.delta.dx == 100 && f.delta.dy == -7),
        isFalse,
        reason: 'the stranger carried it and learned nothing');
  });

  test('SOS reaches a friend and a stranger, with where and who', () async {
    air.link(pa, pc);
    air.link(pc, pb);
    await settle();
    await alice.addFriendFromCode(await bob.myContactCode());
    await bob.addFriendFromCode(await alice.myContactCode());
    bob.setMyDelta(const GeoDelta4(dx: -200, dy: 40));
    alice.setMyDelta(const GeoDelta4(dx: 300, dy: 40));
    await settle();

    alice.triggerSos(description: 'am căzut lângă intrare, nu pot merge');
    await settle(700);

    final atBob = bob.snapshot.messages.where((m) => m.type == PacketType.sos).toList();
    expect(atBob.length, 1);
    expect(atBob.single.verifiedEd25519, isTrue);
    expect(atBob.single.text, contains('la 500 m spre E'));
    expect(atBob.single.text, contains('„am căzut lângă intrare, nu pot merge”'),
        reason: 'what the person wrote reaches the friend');
    expect(atBob.single.text, isNot(contains(RegExp(r'lângă [^•]*\(\d+ m\)'))),
        reason: 'festival zone names are not part of an SOS');
    final atCarol =
        carol.snapshot.messages.where((m) => m.type == PacketType.sos).toList();
    expect(atCarol.length, 1);
    expect(atCarol.single.text, contains('nu pot merge'),
        reason: 'and a stranger who can help');
  });

  test('an SOS the mesh journal refuses stays in the outbox and leaves later', () async {
    air.link(pa, pb);
    await settle();
    final journal = pa.node!.store;
    // No room in the journal, even after evicting other phones' events.
    journal.bytes += journal.maxBytes;
    alice.triggerSos(description: 'TEST');
    await settle();
    expect(bob.snapshot.messages.where((m) => m.type == PacketType.sos), isEmpty);
    final waiting = await aliceStore.loadOutboundQueue();
    expect(waiting.where((p) => p.priority == QoSPriority.criticalP0), hasLength(1));

    air.unlink(pa, pb);
    await settle();
    journal.bytes -= journal.maxBytes;
    air.link(pa, pb);
    await settle(700);
    expect(bob.snapshot.messages.where((m) => m.type == PacketType.sos), hasLength(1));
    expect(await aliceStore.loadOutboundQueue(), isEmpty);
  });

  test('an SOS sent with nobody around claims nothing, then is carried on', () async {
    int alerts(LocalMeshService phone) =>
        phone.snapshot.messages.where((m) => m.type == PacketType.sos).length;

    alice.triggerSos(description: 'TEST');
    await settle();
    expect(alerts(bob), 0);
    final notice = alice.snapshot.notifications.firstWhere((n) => n.isSos);
    expect(notice.title, 'SOS activ');
    expect(notice.body, isNot(contains('primit')),
        reason: 'nobody has received anything yet');

    air.link(pa, pb);
    await settle(700);
    expect(alerts(bob), 1);
    expect(alerts(carol), 0);
    air.link(pb, pc);
    await settle(700);
    expect(alerts(carol), 1, reason: 'Bob carries it to Carol');
    air.unlink(pb, pc);
    await settle();
    air.link(pb, pc);
    await settle(700);
    expect(alerts(carol), 1, reason: 'a reconnection does not show it twice');
  });

  test('the SOS sender sees it saved, then held by a neighbour, counted once', () async {
    alice.triggerSos(description: 'TEST');
    await settle();
    alice.refreshSosProgress();
    expect(alice.snapshot.sos.saved, isTrue);
    expect(alice.snapshot.sos.custodyCount, 0);

    air.link(pa, pb);
    await settle(900);
    alice.refreshSosProgress();
    expect(alice.snapshot.sos.custodyCount, 1);

    air.unlink(pa, pb);
    await settle();
    air.link(pa, pb);
    await settle(900);
    alice.refreshSosProgress();
    expect(alice.snapshot.sos.custodyCount, 1,
        reason: 'the same neighbour reconnecting is not a second holder');
  });

  for (final unnoticed in [false, true]) {
    test(
        'a phone whose app is closed and opened again is back for its friend'
        '${unnoticed ? ', even when the radio link never dropped' : ''}', () async {
      final vault = KeyVault(MemorySecretStore());
      LocalMeshService reopen() => LocalMeshService(
            transport: pa.transport(),
            storeFactory: () async => aliceStore,
            keyVault: vault,
            autoTick: false,
            positionThrottle:
                PositionShareThrottle(minInterval: Duration.zero, minMoveMeters: 0),
            router: liveRouter(),
          );
      alice.dispose();
      pa.powerOff();
      alice = reopen();
      await alice.initialize();
      alice.updateProfile(firstName: 'Alice', lastName: 'Test');
      air.link(pa, pb);
      await settle();
      final toBob = await alice.addFriendFromCode(await bob.myContactCode());
      final toAlice = await bob.addFriendFromCode(await alice.myContactCode());
      await settle();
      alice.setMyDelta(const GeoDelta4(dx: 100, dy: 100));
      alice.sendMessage('dm:${toBob.friendId}', 'inainte');
      await settle(600);
      expect(texts(bob, 'inainte'), hasLength(1));
      expect(alice.snapshot.telemetry.activeBlePeers, 1);

      // Alice closes the app and opens it again; Bob's stays open.
      alice.dispose();
      pa.powerOff(unnoticed: unnoticed);
      await settle();
      expect(bob.snapshot.telemetry.activeBlePeers, unnoticed ? 1 : 0);
      alice = reopen();
      await alice.initialize();
      await settle(900);

      expect(alice.snapshot.telemetry.activeBlePeers, 1, reason: 'Alice sees Bob again');
      expect(bob.snapshot.telemetry.activeBlePeers, 1, reason: 'Bob sees Alice again');
      alice.sendMessage('dm:${toBob.friendId}', 'dupa repornire');
      bob.sendMessage('dm:${toAlice.friendId}', 'te vad din nou');
      alice.setMyDelta(const GeoDelta4(dx: 250, dy: -40));
      await settle(900);
      expect(texts(bob, 'dupa repornire'), hasLength(1));
      expect(texts(alice, 'te vad din nou'), hasLength(1));
      final aliceAtBob = bob.snapshot.friends.firstWhere((f) => f.id == toAlice.friendId);
      expect(aliceAtBob.delta.dx, 250, reason: 'her new position reaches Bob');
    });
  }

  test('a phone that keeps moving still gets its group messages through', () async {
    air.link(pa, pb);
    await settle();
    await alice.addFriendFromCode(await bob.myContactCode());
    await bob.addFriendFromCode(await alice.myContactCode());
    final groupId = alice.createGroup('Cort 7');
    final joined = await bob.joinGroupFromCode(await alice.groupInviteCode(groupId));
    await settle();

    for (var i = 1; i <= 30; i++) {
      alice.setMyDelta(GeoDelta4(dx: i * 3, dy: 0));
      await settle(25);
    }
    alice.sendMessage(groupId, 'si in grup?');
    await settle(700);

    expect(texts(bob, 'si in grup?').single.conversationId, joined.conversationId);
  });

  test('the top bar count follows the links', () async {
    expect(alice.snapshot.telemetry.activeBlePeers, 0);
    air.link(pa, pb);
    await settle(400);
    expect(alice.snapshot.telemetry.activeBlePeers, 1);
    air.unlink(pa, pb);
    await settle(400);
    expect(alice.snapshot.telemetry.activeBlePeers, 0);
  });

  test('two fresh installs do not share a key', () async {
    // Straight after install, before any name change or QR scan.
    final pd = air.addPhone('d');
    final pe = air.addPhone('e');
    final dan = phone(pd);
    final ema = phone(pe);
    addTearDown(dan.dispose);
    addTearDown(ema.dispose);
    await Future.wait([dan.initialize(), ema.initialize()]);
    air.link(pd, pe);
    await settle();

    dan.sendMessage('group:squad-bp42', 'doar pentru grupul meu');
    await settle(600);

    expect(texts(dan, 'doar pentru grupul meu').length, 1);
    expect(pe.storedEvents, greaterThan(0),
        reason: 'the packet did reach the other phone');
    expect(texts(ema, 'doar pentru grupul meu'), isEmpty);
    expect(containsBytes(pe.allBytes, utf8.encode('grupul meu')), isFalse);
  });

  test('a stranger in the middle of a group chat reads nothing', () async {
    air.link(pa, pc);
    air.link(pc, pb);
    await settle();
    final groupId = alice.createGroup('Cort 7');
    await bob.joinGroupFromCode(await alice.groupInviteCode(groupId));
    await settle();

    alice.sendMessage(groupId, 'ne vedem la scena mare');
    await settle(700);

    expect(texts(bob, 'ne vedem la scena mare'), hasLength(1));
    expect(texts(carol, 'ne vedem la scena mare'), isEmpty);
    expect(containsBytes(pc.allBytes, utf8.encode('scena mare')), isFalse,
        reason: 'the relaying stranger holds ciphertext only');
  });

  test('a group message from a QR friend shows their name', () async {
    air.link(pa, pb);
    await settle();
    await alice.addFriendFromCode(await bob.myContactCode());
    await bob.addFriendFromCode(await alice.myContactCode());
    final groupId = alice.createGroup('Cort 7');
    await bob.joinGroupFromCode(await alice.groupInviteCode(groupId));
    await settle();

    alice.sendMessage(groupId, 'cine vine la apa?');
    await settle(600);
    expect(texts(bob, 'cine vine la apa?').single.senderName, 'Alice Test');
  });

  test('a new friend learns where we are at once, without anyone moving', () async {
    air.link(pa, pb);
    await settle();
    alice.setMyDelta(const GeoDelta4(dx: 310, dy: 150));
    bob.setMyDelta(const GeoDelta4(dx: -220, dy: -80));
    await settle();

    final toBob = await alice.addFriendFromCode(await bob.myContactCode());
    final toAlice = await bob.addFriendFromCode(await alice.myContactCode());
    await settle(700);

    expect(alice.snapshot.friends.singleWhere((f) => f.id == toBob.friendId).delta.dx,
        -220);
    expect(bob.snapshot.friends.singleWhere((f) => f.id == toAlice.friendId).delta.dx,
        310);
  });

  test('two phones at the same coordinates stay two separate people', () async {
    air.link(pa, pb);
    await settle();
    final toBob = await alice.addFriendFromCode(await bob.myContactCode());
    final toAlice = await bob.addFriendFromCode(await alice.myContactCode());
    await settle();
    GeoDelta4 bobOnAlicesMap() =>
        alice.snapshot.friends.singleWhere((f) => f.id == toBob.friendId).delta;
    GeoDelta4 aliceOnBobsMap() =>
        bob.snapshot.friends.singleWhere((f) => f.id == toAlice.friendId).delta;

    const table = GeoDelta4(dx: 40, dy: 40);
    alice.setMyDelta(table);
    bob.setMyDelta(table);
    await settle(600);
    expect([bobOnAlicesMap().dx, aliceOnBobsMap().dx], [40, 40]);

    // Only Alice moves.
    alice.setMyDelta(const GeoDelta4(dx: 200, dy: -60));
    await settle(600);
    expect(aliceOnBobsMap().dx, 200);
    expect(bobOnAlicesMap().dx, 40, reason: 'Bob did not move');
    expect(bob.snapshot.me.delta.dx, 40, reason: 'Bob\'s own marker did not move');
    expect(alice.snapshot.me.delta.dx, 200);
    expect(alice.snapshot.friends.any((f) => f.name == 'Alice Test'), isFalse,
        reason: 'a phone is not its own friend');

    // Only Bob moves.
    bob.setMyDelta(const GeoDelta4(dx: -90, dy: 10));
    await settle(600);
    expect(bobOnAlicesMap().dx, -90);
    expect(aliceOnBobsMap().dx, 200, reason: 'Alice did not move');
  });

  test('a phone that keeps moving still gets its direct messages through', () async {
    air.link(pa, pb);
    await settle();
    final toBob = await alice.addFriendFromCode(await bob.myContactCode());
    final toAlice = await bob.addFriendFromCode(await alice.myContactCode());
    await settle();

    for (var i = 1; i <= 30; i++) {
      alice.setMyDelta(GeoDelta4(dx: i * 3, dy: 0));
      await settle(25);
    }
    alice.sendMessage('dm:${toBob.friendId}', 'mai merge chatul?');
    await settle(700);

    expect(texts(bob, 'mai merge chatul?').single.conversationId,
        'dm:${toAlice.friendId}');
    expect(bob.snapshot.friends.singleWhere((f) => f.id == toAlice.friendId).delta.dx,
        90);
  });

  test('ghost mode sends no position and wipes even a previously shared last location',
      () async {
    air.link(pa, pb);
    await settle();
    await alice.addFriendFromCode(await bob.myContactCode());
    final toAlice = await bob.addFriendFromCode(await alice.myContactCode());
    await settle();

    // First Alice shares a real location while visible.
    alice.setMyDelta(const GeoDelta4(dx: 320, dy: -140));
    await settle(600);
    final beforeGhost =
        bob.snapshot.friends.singleWhere((f) => f.id == toAlice.friendId);
    expect(beforeGhost.delta.dx, 320);
    expect(beforeGhost.positionUpdatedAt, isNotNull);
    expect(beforeGhost.isGhost, isFalse);

    // Even if Alice enables Ghost Mode while temporarily out of range and
    // reconnects later through a stranger relay, Bob wipes her last location.
    air.unlink(pa, pb);
    await settle(200);
    alice.toggleGhostMode();
    alice.setMyDelta(const GeoDelta4(dx: 999, dy: 999));
    await settle(300);

    air.link(pa, pc);
    air.link(pc, pb);
    await settle(900);

    final duringGhost =
        bob.snapshot.friends.singleWhere((f) => f.id == toAlice.friendId);
    expect(duringGhost.isGhost, isTrue);
    expect(duringGhost.positionUpdatedAt, isNull);
    expect(duringGhost.delta.dx, 0);
    expect(duringGhost.delta.dy, 0);

    // Turning Ghost Mode OFF restores Alice's live location on Bob's map.
    alice.setMyDelta(const GeoDelta4(dx: 175, dy: 85));
    alice.toggleGhostMode();
    await settle(900);

    final afterGhost =
        bob.snapshot.friends.singleWhere((f) => f.id == toAlice.friendId);
    expect(afterGhost.isGhost, isFalse);
    expect(afterGhost.positionUpdatedAt, isNotNull);
    expect(afterGhost.delta.dx, 175);
    expect(afterGhost.delta.dy, 85);
  });

  test('live position rate fits the live router budget, not the default one', () {
    // One sender, a position a second to five friends plus the squad copy,
    // for a minute; then a chat message.
    IngressDecision lastDecision(MeshRouter router) {
      final start = DateTime(2026, 12, 12, 18);
      var id = 0;
      WireMeshPacket packet(PacketType type) => WireMeshPacket(
            type: type,
            priority: QoSPriority.normalP2,
            ttl: 6,
            hopCount: 0,
            msgIdBytes: Uint8List.fromList(
                [0, 0, 0, 0, (++id >> 16) & 0xFF, (id >> 8) & 0xFF, id & 0xFF, 1]),
            senderKeyId: Uint8List.fromList([9, 9, 9, 9]),
            timestampSec: 1000,
            geoHint: const GeoDelta4(dx: kGhostCoordSentinel, dy: kGhostCoordSentinel),
            payload: Uint8List(4),
          );
      IngressDecision evaluate(WireMeshPacket p, DateTime at) => router.evaluateInbound(
            packet: p,
            signatureVerified: false,
            relayRole: RelayRole.relay,
            batteryPct: 80,
            isCharging: false,
            now: at,
          );
      for (var second = 0; second < 60; second++) {
        for (var copy = 0; copy < 6; copy++) {
          evaluate(packet(PacketType.squadLocation), start.add(Duration(seconds: second)));
        }
      }
      // The message arrives in the same second as that second's positions.
      final at = start.add(const Duration(seconds: 61));
      for (var copy = 0; copy < 6; copy++) {
        evaluate(packet(PacketType.squadLocation), at);
      }
      return evaluate(packet(PacketType.squadChat), at);
    }

    expect(lastDecision(MeshRouter()), IngressDecision.dropRateLimited,
        reason: 'the default budget is what broke messaging');
    expect(lastDecision(liveRouter()), isNot(IngressDecision.dropRateLimited));
  });
}
