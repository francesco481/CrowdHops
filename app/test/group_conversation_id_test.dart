import 'dart:io';

import 'package:crowdhops/crypto/group_invite.dart';
import 'package:crowdhops/crypto/squad_cipher.dart';
import 'package:crowdhops/domain/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/fake_mesh.dart';

void main() {
  sqfliteFfiInit();
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('crowdhops_gid_'));
  tearDown(() async {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    try {
      dir.deleteSync(recursive: true);
    } on FileSystemException {
      // SQLite may still hold the file on Windows.
    }
  });

  group('invite format', () {
    test('carries the conversation id; old codes without it still parse',
        () async {
      final squad = await SquadKey.generate();
      final withId = await GroupInviteCode.parse(GroupInviteCode.encode(
          name: 'Plaja', squad: squad, conversationId: 'group:a1b2c3'));
      expect(withId.conversationId, 'group:a1b2c3');

      final old = await GroupInviteCode.parse(
          GroupInviteCode.encode(name: 'Plaja', squad: squad));
      expect(old.conversationId, isNull);
      expect(old.squad.rootKey, squad.rootKey);
    });

    test('an unusable id is ignored, the invite still works', () async {
      final squad = await SquadKey.generate();
      for (final bad in ['dm:f-alex', 'group:', 'group:${'x' * 40}', 'group:a b']) {
        final code = GroupInviteCode.encode(name: 'G', squad: squad);
        final tampered = '$code&id=${Uri.encodeQueryComponent(bad)}';
        final invite = await GroupInviteCode.parse(tampered);
        expect(invite.conversationId, isNull, reason: bad);
        expect(invite.squad.rootKey, squad.rootKey);
      }
    });
  });

  test('on the real service, a joined group receives the inviter\'s messages',
      () async {
    final ana = await phone(dir, 'ana', sharedGroup: false);
    final bob = await phone(dir, 'bob', sharedGroup: false);

    final groupId = ana.service.createGroup('Plaja');
    final joined =
        await bob.service.joinGroupFromCode(await ana.service.groupInviteCode(groupId));
    expect(joined.alreadyMember, isFalse);
    expect(joined.conversationId, groupId);
    final conv =
        bob.service.snapshot.conversations.firstWhere((c) => c.id == groupId);
    expect(conv.title, 'Plaja');
    expect(conv.kind, ConversationKind.group);

    ana.service.sendMessage(groupId, 'Ne vedem la scena 2');
    await settle();
    final packet = ana.transport.sentPackets
        .lastWhere((p) => p.type == PacketType.squadChat);
    bob.transport.deliver('ana-phone', packet.encode());
    await settle();

    final groupMsgs = bob.service.snapshot.messages
        .where((m) => m.conversationId == groupId)
        .toList();
    expect(groupMsgs.map((m) => m.text), contains('Ne vedem la scena 2'));
    expect(groupMsgs.last.senderName, ana.service.snapshot.me.fullName);
    expect(groupMsgs.last.senderName, isNot(startsWith('Node-')));

    final again =
        await bob.service.joinGroupFromCode(await ana.service.groupInviteCode(groupId));
    expect(again.alreadyMember, isTrue);
    ana.service.dispose();
    bob.service.dispose();
  });
}
