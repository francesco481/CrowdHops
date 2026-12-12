// Three phones, each with the whole stack (service, encryption, router,
// local store), joined by the Ditto transport over a fake store that copies
// documents hop by hop. No simulator, no shared keys.
import 'dart:convert';
import 'dart:typed_data';

import 'package:crowdhops/backend/live_tuning.dart';
import 'package:crowdhops/backend/local_mesh_service.dart';
import 'package:crowdhops/backend/position_share.dart';
import 'package:crowdhops/backend/routing/mesh_router.dart';
import 'package:crowdhops/backend/protocol/wire_codec.dart';
import 'package:crowdhops/backend/storage/local_store.dart';
import 'package:crowdhops/backend/transport/ditto_mesh_transport.dart';
import 'package:crowdhops/domain/models.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_ditto_mesh.dart';

Future<void> settle([int ms = 120]) => Future<void>.delayed(Duration(milliseconds: ms));

/// No packet a relay holds says where its sender is.
void expectNoPositionInHeaders(FakePhone relay) {
  final docs = relay.docs(DittoMeshTransport.packetCollection);
  expect(docs, isNotEmpty);
  for (final doc in docs) {
    expect(WireMeshPacket.decode(doc.bytes).hasValidGeoHint, isFalse,
        reason: 'a packet header carries no position');
  }
}

bool containsBytes(Uint8List haystack, List<int> needle) {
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
  late FakeMesh mesh;
  late FakePhone pa, pb, pc;
  late LocalMeshService alice, bob, carol;

  LocalMeshService phone(FakePhone p) => LocalMeshService(
        transport: p.transport(),
        storeFactory: () async => InMemoryMeshStore(),
        autoTick: false,
        // Faster than the app ever sends: no minimum interval.
        positionThrottle:
            PositionShareThrottle(minInterval: Duration.zero, minMoveMeters: 0),
        router: liveRouter(),
      );

  List<MeshMessage> texts(LocalMeshService s, String text) =>
      s.snapshot.messages.where((m) => m.text == text).toList();

  setUp(() async {
    mesh = FakeMesh();
    pa = mesh.addPhone('a');
    pb = mesh.addPhone('b');
    pc = mesh.addPhone('c');
    alice = phone(pa);
    bob = phone(pb);
    carol = phone(pc);
    await Future.wait([alice.initialize(), bob.initialize(), carol.initialize()]);
    // What a user does first: set a name. The app then starts clean, with new
    // keys and without the demo friends and groups.
    alice.updateProfile(firstName: 'Alice', lastName: 'Test');
    bob.updateProfile(firstName: 'Bob', lastName: 'Test');
    carol.updateProfile(firstName: 'Carol', lastName: 'Test');
    await settle(250);
  });

  tearDown(() {
    alice.dispose();
    bob.dispose();
    carol.dispose();
  });

  test('two fresh installs do not share a key', () async {
    // Straight after install, before any name change or QR scan.
    final pd = mesh.addPhone('d');
    final pe = mesh.addPhone('e');
    final dan = phone(pd);
    final ema = phone(pe);
    addTearDown(dan.dispose);
    addTearDown(ema.dispose);
    await Future.wait([dan.initialize(), ema.initialize()]);
    mesh.link(pd, pe);
    await settle();

    dan.sendSquadMessage('doar pentru grupul meu');
    await settle();

    expect(texts(dan, 'doar pentru grupul meu').length, 1);
    expect(pe.docs(DittoMeshTransport.packetCollection), isNotEmpty,
        reason: 'the packet did reach the other phone');
    expect(texts(ema, 'doar pentru grupul meu'), isEmpty);
    expect(containsBytes(pe.allBytes, utf8.encode('grupul meu')), isFalse);
  });

  test('group by QR invite: both directions, right conversation, strangers out', () async {
    mesh.link(pa, pb);
    mesh.link(pb, pc);
    final groupId = alice.createGroup('Cort 7');
    final joined = await bob.joinGroupFromCode(await alice.groupInviteCode(groupId));
    await settle();

    alice.sendMessage(groupId, 'ne vedem la scena mare');
    await settle();
    expect(texts(bob, 'ne vedem la scena mare').single.conversationId,
        joined.conversationId);

    bob.sendMessage(joined.conversationId, 'vin in 5 minute');
    await settle();
    expect(texts(alice, 'vin in 5 minute').single.conversationId, groupId);

    expect(texts(carol, 'ne vedem la scena mare'), isEmpty);
    expect(texts(carol, 'vin in 5 minute'), isEmpty);
    expect(containsBytes(pc.allBytes, utf8.encode('scena mare')), isFalse,
        reason: 'the relaying stranger holds ciphertext only');
    expectNoPositionInHeaders(pc);
  });

  test('direct message by QR: the friend reads it, the relay cannot', () async {
    // Alice and Bob are never linked: Carol, a stranger, carries the packet.
    mesh.link(pa, pc);
    mesh.link(pc, pb);
    final toBob = await alice.addFriendFromCode(await bob.myContactCode());
    final toAlice = await bob.addFriendFromCode(await alice.myContactCode());
    await settle();

    alice.sendMessage('dm:${toBob.friendId}', 'unde esti?');
    await settle();

    expect(texts(bob, 'unde esti?').single.conversationId, 'dm:${toAlice.friendId}');
    expect(texts(carol, 'unde esti?'), isEmpty);
    expect(containsBytes(pc.allBytes, utf8.encode('unde esti?')), isFalse);
    expectNoPositionInHeaders(pc);
  });

  test('position: friends see it through a stranger, the stranger does not', () async {
    mesh.link(pa, pc);
    mesh.link(pc, pb);
    await alice.addFriendFromCode(await bob.myContactCode());
    final toAlice = await bob.addFriendFromCode(await alice.myContactCode());
    await settle();

    expect(
      bob.snapshot.friends
          .singleWhere((f) => f.id == toAlice.friendId)
          .positionUpdatedAt,
      isNull,
    );

    alice.setMyDelta(const GeoDelta4(dx: 123, dy: -77));
    await settle();

    final aliceOnBobsMap =
        bob.snapshot.friends.singleWhere((f) => f.id == toAlice.friendId);
    expect(aliceOnBobsMap.delta.dx, 123);
    expect(aliceOnBobsMap.delta.dy, -77);
    expect(aliceOnBobsMap.positionUpdatedAt, isNotNull);
    expect(aliceOnBobsMap.name, 'Alice Test');

    // Carol relayed everything and learned nothing about where Alice is.
    expect(carol.snapshot.friends.any((f) => f.delta.dx == 123 && f.delta.dy == -77),
        isFalse);
    for (final doc in pc.docs(DittoMeshTransport.beaconCollection)) {
      expect(BeaconFrame.decode(doc.bytes).isGhostLocation, isTrue,
          reason: 'a public beacon carries no exact position');
    }
    expectNoPositionInHeaders(pc);

    // A radio transport can hand a phone its own packet back.
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    for (final doc in pa.docs(DittoMeshTransport.packetCollection)) {
      pa.inject(DittoMeshTransport.packetCollection,
          MeshDoc(id: 'echo-${doc.id}', bytes: doc.bytes, unixSec: now));
    }
    await settle();
    expect(alice.snapshot.friends.any((f) => f.name == 'Alice Test'), isFalse,
        reason: 'a phone is not its own friend');
  });

  test('position: stored once per reader, replaced on every move', () async {
    mesh.link(pa, pb);
    await alice.addFriendFromCode(await bob.myContactCode());
    await bob.addFriendFromCode(await alice.myContactCode());
    alice.setMyDelta(const GeoDelta4(dx: 0, dy: 0));
    await settle();
    alice.setMyDelta(const GeoDelta4(dx: 5, dy: 5));
    await settle();
    final before = pb.docs(DittoMeshTransport.packetCollection).length;

    for (var i = 1; i <= 5; i++) {
      alice.setMyDelta(GeoDelta4(dx: i * 20, dy: 0));
      await settle(60);
    }

    expect(pb.docs(DittoMeshTransport.packetCollection).length, before,
        reason: 'five moves must not add five documents');
    expect(bob.snapshot.friends.any((f) => f.delta.dx == 100 && f.delta.dy == 0),
        isTrue);
  });

  test('SOS from a friend arrives through a stranger, signature verified', () async {
    mesh.link(pa, pc);
    mesh.link(pc, pb);
    await alice.addFriendFromCode(await bob.myContactCode());
    await bob.addFriendFromCode(await alice.myContactCode());
    await settle();

    bob.setMyDelta(const GeoDelta4(dx: -200, dy: 40));
    alice.setMyDelta(const GeoDelta4(dx: 300, dy: 40));
    await settle();
    alice.triggerSos();
    await settle(250);

    final atBob = bob.snapshot.messages.where((m) => m.type == PacketType.sos).toList();
    expect(atBob.length, 1);
    expect(atBob.single.verifiedEd25519, isTrue);
    expect(atBob.single.senderName, contains('Alice Test'));
    expect(atBob.single.text, contains('la 500 m spre E'),
        reason: 'the receiver must learn where the sender is');
    expect(atBob.single.text, contains('GPS 44.'));
    expect(atBob.single.text, contains('Alergii:'));
    expect(
        bob.snapshot.conversations.any((c) => c.id == atBob.single.conversationId),
        isTrue,
        reason: 'the SOS must land in a conversation the user can open');

    // An SOS is for everyone in reach: it carries the sender's public key,
    // so a stranger verifies it too.
    final atCarol =
        carol.snapshot.messages.where((m) => m.type == PacketType.sos).toList();
    expect(atCarol.length, 1);
    expect(atCarol.single.verifiedEd25519, isTrue);
  });

  test('a group message from a QR friend shows their name', () async {
    mesh.link(pa, pb);
    await alice.addFriendFromCode(await bob.myContactCode());
    await bob.addFriendFromCode(await alice.myContactCode());
    final groupId = alice.createGroup('Cort 7');
    await bob.joinGroupFromCode(await alice.groupInviteCode(groupId));
    await settle();

    alice.sendMessage(groupId, 'cine vine la apa?');
    await settle();
    expect(texts(bob, 'cine vine la apa?').single.senderName, 'Alice Test');
  });

  test('a new friend learns where we are at once, without anyone moving', () async {
    mesh.link(pa, pb);
    alice.setMyDelta(const GeoDelta4(dx: 310, dy: 150));
    bob.setMyDelta(const GeoDelta4(dx: -220, dy: -80));
    await settle();

    final toBob = await alice.addFriendFromCode(await bob.myContactCode());
    final toAlice = await bob.addFriendFromCode(await alice.myContactCode());
    await settle();

    expect(alice.snapshot.friends.singleWhere((f) => f.id == toBob.friendId).delta.dx,
        -220);
    expect(bob.snapshot.friends.singleWhere((f) => f.id == toAlice.friendId).delta.dx,
        310);
  });

  test('two phones at the same coordinates stay two separate people', () async {
    mesh.link(pa, pb);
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
    await settle();
    expect([bobOnAlicesMap().dx, aliceOnBobsMap().dx], [40, 40]);

    // Only Alice moves.
    alice.setMyDelta(const GeoDelta4(dx: 200, dy: -60));
    await settle();
    expect(aliceOnBobsMap().dx, 200);
    expect(bobOnAlicesMap().dx, 40, reason: 'Bob did not move');
    expect(bob.snapshot.me.delta.dx, 40, reason: 'Bob\'s own marker did not move');
    expect(alice.snapshot.me.delta.dx, 200);

    // Only Bob moves.
    bob.setMyDelta(const GeoDelta4(dx: -90, dy: 10));
    await settle();
    expect(bobOnAlicesMap().dx, -90);
    expect(aliceOnBobsMap().dx, 200, reason: 'Alice did not move');
  });

  test('a phone that keeps moving still gets its messages through', () async {
    mesh.link(pa, pb);
    final toBob = await alice.addFriendFromCode(await bob.myContactCode());
    final toAlice = await bob.addFriendFromCode(await alice.myContactCode());
    final groupId = alice.createGroup('Cort 7');
    final joined = await bob.joinGroupFromCode(await alice.groupInviteCode(groupId));
    await settle();

    // Forty moves: eighty position packets from Alice, one after another.
    for (var i = 1; i <= 40; i++) {
      alice.setMyDelta(GeoDelta4(dx: i * 3, dy: 0));
      await settle(15);
    }
    alice.sendMessage('dm:${toBob.friendId}', 'mai merge chatul?');
    await settle(250);

    alice.sendMessage(groupId, 'si in grup?');
    await settle(250);

    expect(texts(bob, 'mai merge chatul?').single.conversationId,
        'dm:${toAlice.friendId}');
    // A group message carries Alice's own sender id, like her positions do,
    // so it competes with them for the same budget on Bob's phone.
    expect(texts(bob, 'si in grup?').single.conversationId, joined.conversationId);
    expect(bob.snapshot.friends.singleWhere((f) => f.id == toAlice.friendId).delta.dx,
        120);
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

  test('ghost mode sends no position', () async {
    mesh.link(pa, pb);
    await alice.addFriendFromCode(await bob.myContactCode());
    final toAlice = await bob.addFriendFromCode(await alice.myContactCode());
    await settle();

    alice.toggleGhostMode();
    await settle();
    alice.setMyDelta(const GeoDelta4(dx: 999, dy: 999));
    await settle();

    final onMap = bob.snapshot.friends.singleWhere((f) => f.id == toAlice.friendId);
    expect(onMap.delta.dx == 999, isFalse);
  });
}
