import 'dart:convert';

import 'package:crowdhops/crypto/dm_cipher.dart';
import 'package:crowdhops/domain/models.dart';
import 'package:crowdhops/services/crypto_mesh_sim.dart';
import 'package:crowdhops/services/mock_mesh_service.dart';
import 'package:flutter_test/flutter_test.dart';

MeshMessage lastIn(MockMeshService s, String conversationId) => s
    .snapshot.messages
    .where((m) => m.conversationId == conversationId)
    .last;

void expectEncryptedPath(MeshMessage m) {
  expect(m.encryptedE2EE, isTrue);
  expect(m.wireTrace.first.role, HopRole.sender);
  expect(m.wireTrace.last.role, HopRole.recipient);
  expect(m.wireTrace.last.canRead, isTrue);
  final relays = m.wireTrace.where((h) => h.role == HopRole.relay).toList();
  expect(relays, isNotEmpty);
  expect(relays.every((h) => !h.canRead), isTrue,
      reason: 'no relay may decrypt the message');
  expect(m.hopCount, relays.length);
  for (final h in m.wireTrace) {
    expect(h.bytesOnAir, lessThanOrEqualTo(180));
  }
}

void main() {
  test('my DM to Alex is decrypted only by Alex', () async {
    final s = MockMeshService(autoTick: false);
    s.sendMessage('dm:f-alex', 'Vin spre gard acum');
    await s.idle;

    final m = lastIn(s, 'dm:f-alex');
    expect(m.text, 'Vin spre gard acum');
    expect(m.type, PacketType.directMessage);
    expect(m.senderId, 'me-local');
    expect(m.wireTrace.last.node, 'Alex');
    expectEncryptedPath(m);
    s.dispose();
  });

  test('incoming DM text and sender come out of decryption', () async {
    final s = MockMeshService(autoTick: false);
    s.simulateIncomingMessage(); // first prompt: Alex -> me, DM
    await s.idle;

    final m = lastIn(s, 'dm:f-alex');
    expect(m.text, 'Suntem pe stânga la Main Stage, hai încoace!');
    expect(m.senderId, 'f-alex');
    expect(m.senderName, 'Alex');
    expect(m.wireTrace.last.node, 'Tu');
    expectEncryptedPath(m);
    expect(s.snapshot.activeBanner?.title, 'Alex');
    s.dispose();
  });

  test('squad message: relays cannot read, a member can', () async {
    final s = MockMeshService(autoTick: false);
    s.sendSquadMessage('Ne vedem la Bar #4 🔥');
    await s.idle;

    final m = lastIn(s, 'group:squad-bp42');
    expect(m.text, 'Ne vedem la Bar #4 🔥');
    expect(m.type, PacketType.squadChat);
    expectEncryptedPath(m);
    s.dispose();
  });

  test('long messages are split into packets and arrive intact', () async {
    final s = MockMeshService(autoTick: false);
    final long = List.filled(30, 'ăîșț 🔥 ').join(); // ~330 UTF-8 bytes
    s.sendMessage('dm:f-mara', long);
    await s.idle;

    final m = lastIn(s, 'dm:f-mara');
    expect(m.text, long.trim());
    expectEncryptedPath(m);
    s.dispose();
  });

  test('smart meeting in a DM goes through DM encryption', () async {
    final s = MockMeshService(autoTick: false);
    s.proposeSmartMeeting(
      'dm:f-alex',
      const MeetingRecommendation(
        zoneId: 4,
        zoneName: 'Bar Nord #4',
        delta: GeoDelta4(dx: 145, dy: 95),
        avgDistM: 120,
        maxDistM: 180,
        neighborDensity: 34,
        memberDistances: {},
      ),
    );
    expect(s.snapshot.activeMeeting?.zoneName, 'Bar Nord #4');
    await s.idle;

    final m = lastIn(s, 'dm:f-alex');
    expect(m.type, PacketType.squadLocation);
    expect(m.wireTrace.last.node, 'Alex');
    expectEncryptedPath(m);
    s.dispose();
  });

  test('chunkUtf8 never splits a character', () {
    const text = 'a🔥ăb🔥🔥c';
    for (var max = 4; max <= 12; max++) {
      final chunks = chunkUtf8(text, max);
      for (final c in chunks) {
        expect(c.length, lessThanOrEqualTo(max));
        utf8.decode(c); // throws if a character was cut
      }
      expect(utf8.decode(chunks.expand((c) => c).toList()), text);
    }
    expect(chunkUtf8('', DmCipher.maxPlaintext).length, 1);
  });
}
