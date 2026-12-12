// The whole app on three phones, joined by the team's own mesh protocol
// (mock-protocol/PROTOCOL-V1.md) instead of Ditto. The protocol cores are
// linked in memory; everything above them is the real code.
import 'dart:convert';

import 'package:crowdhops/backend/live_tuning.dart';
import 'package:crowdhops/backend/local_mesh_service.dart';
import 'package:crowdhops/backend/position_share.dart';
import 'package:crowdhops/backend/storage/local_store.dart';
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

  LocalMeshService phone(MemoryPhone p) => LocalMeshService(
        transport: p.transport(),
        storeFactory: () async => InMemoryMeshStore(),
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
        reason: 'no Costinești zone names on the București map');
    final atCarol =
        carol.snapshot.messages.where((m) => m.type == PacketType.sos).toList();
    expect(atCarol.length, 1);
    expect(atCarol.single.text, contains('nu pot merge'),
        reason: 'and a stranger who can help');
  });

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
}
