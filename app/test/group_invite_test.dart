import 'dart:convert';

import 'package:crowdhops/crypto/group_invite.dart';
import 'package:crowdhops/crypto/identity.dart';
import 'package:crowdhops/crypto/key_vault.dart';
import 'package:crowdhops/crypto/squad_cipher.dart';
import 'package:crowdhops/domain/l10n.dart';
import 'package:crowdhops/domain/models.dart';
import 'package:crowdhops/services/mock_mesh_service.dart';
import 'package:crowdhops/ui/widgets/friend_qr_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class Phone {
  Phone() : store = MemorySecretStore() {
    service = MockMeshService(autoTick: false, keyVault: KeyVault(store));
  }
  final MemorySecretStore store;
  late final MockMeshService service;
}

Conversation conv(MockMeshService s, String id) =>
    s.snapshot.conversations.firstWhere((c) => c.id == id);

void main() {
  group('GroupInviteCode', () {
    test('follows the CONTRACT.md format and round-trips', () async {
      final squad = await SquadKey.generate();
      final code = GroupInviteCode.encode(name: 'Plaja Nord', squad: squad);
      expect(code, startsWith('crowdhops://join?v=1&name='));
      expect(Uri.parse(code).queryParameters['k'], isNot(contains('=')));

      final invite = await GroupInviteCode.parse(code);
      expect(invite.name, 'Plaja Nord');
      expect(invite.squad.rootKey, squad.rootKey);
      expect(invite.squad.groupTag, squad.groupTag);
    });

    test('rejects friend codes and broken invites', () async {
      final good = GroupInviteCode.encode(
          name: 'G', squad: await SquadKey.generate());
      final bad = [
        'crowdhops://friend?v=1&n=A&x=AAAA&s=AAAA',
        good.replaceFirst('v=1', 'v=2'),
        good.replaceFirst(RegExp(r'k=[^&]+'), 'k=AAAA'),
        good.replaceFirst(RegExp(r'&k=[^&]+'), ''),
        'crowdhops://join',
      ];
      for (final b in bad) {
        await expectLater(GroupInviteCode.parse(b), throwsFormatException,
            reason: b);
      }
    });
  });

  group('two phones sharing a group by QR', () {
    test('the joiner gets the group with its name and the same key', () async {
      final ana = Phone();
      final bob = Phone();
      final groupId = ana.service.createGroup('Plaja');
      await ana.service.idle;

      final joined = await bob.service
          .joinGroupFromCode(await ana.service.groupInviteCode(groupId));
      expect(joined.alreadyMember, isFalse);
      expect(joined.name, 'Plaja');
      expect(conv(bob.service, joined.conversationId).kind, ConversationKind.group);
      expect(conv(bob.service, joined.conversationId).title, 'Plaja');

      final anaKey = await (await ana.service.cryptoSim).squadKeyFor(groupId);
      final bobKey = await (await bob.service.cryptoSim)
          .squadKeyFor(joined.conversationId);
      expect(bobKey.rootKey, anaKey.rootKey);

      // A message Bob's phone seals opens on Ana's phone.
      final packet = await SquadCipher.seal(
        squad: bobKey,
        sender: await Identity.generate(),
        plaintext: utf8.encode('Am ajuns'),
      );
      expect((await SquadCipher.open(packet, [anaKey]))?.text, 'Am ajuns');
      ana.service.dispose();
      bob.service.dispose();
    });

    test('joining twice does not duplicate the group', () async {
      final ana = Phone();
      final bob = Phone();
      final code =
          await ana.service.groupInviteCode(ana.service.createGroup('Plaja'));
      final first = await bob.service.joinGroupFromCode(code);
      final second = await bob.service.joinGroupFromCode(code);
      expect(second.alreadyMember, isTrue);
      expect(second.conversationId, first.conversationId);
      expect(
        bob.service.snapshot.conversations
            .where((c) => c.id == first.conversationId),
        hasLength(1),
      );
      ana.service.dispose();
      bob.service.dispose();
    });

    test('scanning your own invite points to the group you already have',
        () async {
      final ana = Phone();
      final id = ana.service.createGroup('Plaja');
      final r = await ana.service
          .joinGroupFromCode(await ana.service.groupInviteCode(id));
      expect(r.alreadyMember, isTrue);
      expect(r.conversationId, id);
      ana.service.dispose();
    });

    test('only groups have an invite code', () async {
      final ana = Phone();
      await expectLater(
          ana.service.groupInviteCode('dm:f-alex'), throwsArgumentError);
      await expectLater(
          ana.service.joinGroupFromCode('crowdhops://join?v=1&name=x'),
          throwsFormatException);
      ana.service.dispose();
    });

    test('a message to a joined group: relays cannot read, no fake reader',
        () async {
      final ana = Phone();
      final bob = Phone();
      final code =
          await ana.service.groupInviteCode(ana.service.createGroup('Plaja'));
      final joined = await bob.service.joinGroupFromCode(code);
      bob.service.sendMessage(joined.conversationId, 'Ne vedem la scena 2');
      await bob.service.idle;

      final m = bob.service.snapshot.messages
          .lastWhere((m) => m.conversationId == joined.conversationId);
      expect(m.text, 'Ne vedem la scena 2');
      expect(m.type, PacketType.squadChat);
      final relays = m.wireTrace.where((h) => h.role == HopRole.relay);
      expect(relays, isNotEmpty);
      expect(relays.every((h) => !h.canRead), isTrue);
      expect(m.wireTrace.any((h) => h.role == HopRole.recipient), isFalse);
      ana.service.dispose();
      bob.service.dispose();
    });

    test('created and joined groups survive a restart, with names', () async {
      final ana = Phone();
      final bob = Phone();
      final created = bob.service.createGroup('Cort 7');
      await bob.service.idle;
      final joined = await bob.service.joinGroupFromCode(
          await ana.service.groupInviteCode(ana.service.createGroup('Plaja')));
      bob.service.dispose();

      final restarted =
          MockMeshService(autoTick: false, keyVault: KeyVault(bob.store));
      await restarted.cryptoSim;
      expect(conv(restarted, created).title, 'Cort 7');
      expect(conv(restarted, joined.conversationId).title, 'Plaja');
      ana.service.dispose();
      restarted.dispose();
    });
  });

  test('KeyVault still reads squad keys saved in the first format', () async {
    final squad = await SquadKey.generate();
    final store = MemorySecretStore()
      ..values[KeyVault.squadsKey] =
          jsonEncode({'group:old': base64Encode(squad.rootKey)});
    final vault = KeyVault(store);
    expect((await vault.loadSquads())['group:old']!.rootKey, squad.rootKey);
    expect(await vault.loadSquadNames(), isEmpty);
  });

  testWidgets('the Scan tab joins a group from a pasted invite',
      (tester) async {
    final ana = Phone();
    final bob = Phone();
    final code = (await tester.runAsync(() async {
      final id = ana.service.createGroup('Plaja');
      return ana.service.groupInviteCode(id);
    }))!;
    await tester.runAsync(() => bob.service.cryptoSim);

    String? opened;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: FriendQrSheet(
          service: bob.service,
          l10n: const L10n(AppLanguage.en),
          onOpenChat: (id) => opened = id,
          enableCamera: false,
        ),
      ),
    ));
    await tester.tap(find.text('Scan'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), code);
    await tester.tap(find.text('Add'));
    for (var i = 0; i < 5 && find.text('You joined Plaja').evaluate().isEmpty; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    expect(find.text('You joined Plaja'), findsOneWidget);

    await tester.tap(find.text('Open chat'));
    await tester.pumpAndSettle();
    expect(opened, startsWith('group:'));

    ana.service.dispose();
    bob.service.dispose();
  });
}
