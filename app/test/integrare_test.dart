// Three phones, each with the whole stack (service, encryption, router,
// local store), joined by the Ditto transport over a fake store that copies
// documents hop by hop. No simulator, no shared keys.
import 'dart:convert';
import 'dart:typed_data';

import 'package:crowdhops/backend/local_mesh_service.dart';
import 'package:crowdhops/backend/position_share.dart';
import 'package:crowdhops/backend/protocol/wire_codec.dart';
import 'package:crowdhops/backend/storage/local_store.dart';
import 'package:crowdhops/backend/transport/ditto_mesh_transport.dart';
import 'package:crowdhops/domain/models.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_mesh.dart';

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
        positionThrottle: PositionShareThrottle(minInterval: Duration.zero),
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

    alice.setMyDelta(const GeoDelta4(dx: 123, dy: -77));
    await settle();

    final aliceOnBobsMap =
        bob.snapshot.friends.singleWhere((f) => f.id == toAlice.friendId);
    expect(aliceOnBobsMap.delta.dx, 123);
    expect(aliceOnBobsMap.delta.dy, -77);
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

  test('position: a group member appears on the map without a friend QR', () async {
    mesh.link(pa, pb);
    final groupId = alice.createGroup('Cort 7');
    await bob.joinGroupFromCode(await alice.groupInviteCode(groupId));
    await settle();

    bob.setMyDelta(const GeoDelta4(dx: -50, dy: 210));
    await settle();

    final bobOnAlicesMap =
        alice.snapshot.friends.singleWhere((f) => f.name == 'Bob Test');
    expect(bobOnAlicesMap.delta.dx, -50);
    expect(bobOnAlicesMap.delta.dy, 210);
  });

  test('position: stored once per reader, replaced on every move', () async {
    mesh.link(pa, pb);
    await alice.addFriendFromCode(await bob.myContactCode());
    await bob.addFriendFromCode(await alice.myContactCode());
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

    alice.triggerSos();
    await settle(250);

    final atBob = bob.snapshot.messages.where((m) => m.type == PacketType.sos).toList();
    expect(atBob.length, 1);
    expect(atBob.single.verifiedEd25519, isTrue);
    expect(atBob.single.senderName, contains('Alice Test'));
    expect(
        bob.snapshot.conversations.any((c) => c.id == atBob.single.conversationId),
        isTrue,
        reason: 'the SOS must land in a conversation the user can open');

    // Carol does not know Alice's key, so she cannot tell a real SOS from a
    // forged one and shows nothing; she still carried it to Bob.
    expect(carol.snapshot.messages.where((m) => m.type == PacketType.sos), isEmpty);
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

  test('SharedPosition survives a round trip and rejects junk', () {
    const p = SharedPosition(
      delta: GeoDelta4(dx: -32767, dy: 32767),
      batteryPct: 7,
      keyIdHex: 'a1b2c3d4',
      name: 'Ștefan | Popescu-Întorsureanu cel Mare și Lung',
    );
    final text = p.encode();
    expect(utf8.encode(text).length, lessThanOrEqualTo(86));
    final back = SharedPosition.tryParse(text)!;
    expect(back.delta.dx, -32767);
    expect(back.delta.dy, 32767);
    expect(back.batteryPct, 7);
    expect(back.keyIdHex, 'a1b2c3d4');
    expect(back.name.startsWith('Ștefan'), isTrue);

    expect(SharedPosition.tryParse('salut'), isNull);
    expect(SharedPosition.tryParse('p1|1|2|3|nothex!|x'), isNull);
    expect(SharedPosition.tryParse('p1|99999|2|3|a1b2c3d4|x'), isNull);
    expect(SharedPosition.tryParse('p2|1|2|3|a1b2c3d4|x'), isNull);
  });

  test('PositionShareThrottle: move, interval, heartbeat', () {
    final t = PositionShareThrottle();
    final t0 = DateTime(2026, 12, 12, 16);
    const here = GeoDelta4(dx: 0, dy: 0);
    const near = GeoDelta4(dx: 3, dy: 0);
    const far = GeoDelta4(dx: 30, dy: 0);

    expect(t.shouldSend(here, t0), isTrue);
    t.markSent(here, t0);
    expect(t.shouldSend(far, t0.add(const Duration(seconds: 5))), isFalse);
    expect(t.shouldSend(near, t0.add(const Duration(seconds: 30))), isFalse);
    expect(t.shouldSend(far, t0.add(const Duration(seconds: 11))), isTrue);
    expect(t.shouldSend(here, t0.add(const Duration(seconds: 61))), isTrue);
  });
}
