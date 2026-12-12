import 'dart:convert';

import 'package:crowdhops/crypto/contact_code.dart';
import 'package:crowdhops/crypto/dm_cipher.dart';
import 'package:crowdhops/crypto/identity.dart';
import 'package:crowdhops/crypto/key_vault.dart';
import 'package:crowdhops/domain/l10n.dart';
import 'package:crowdhops/domain/models.dart';
import 'package:crowdhops/services/mock_mesh_service.dart';
import 'package:crowdhops/ui/widgets/friend_qr_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';

/// A simulated phone with its own secure storage.
class Phone {
  Phone() : store = MemorySecretStore() {
    service = MockMeshService(autoTick: false, keyVault: KeyVault(store));
  }
  final MemorySecretStore store;
  late final MockMeshService service;

  Future<Identity> identity() => KeyVault(store).loadOrCreateIdentity();
}

void main() {
  group('ContactCode', () {
    late Identity ana;
    setUpAll(() async => ana = await Identity.generate());

    test('round-trips name and both public keys', () async {
      final code = ContactCode.encode(name: 'Ana Pop', identity: ana.publicIdentity);
      expect(code, startsWith('crowdhops://friend?v=1&'));
      final c = await ContactCode.parse(code);
      expect(c.name, 'Ana Pop');
      expect(c.identity.dhPublicKey, ana.publicIdentity.dhPublicKey);
      expect(c.identity.signPublicKey, ana.publicIdentity.signPublicKey);
      expect(c.id, 'c-${ana.publicIdentity.keyIdHex}');
    });

    test('is short enough for a quick scan and holds no secret', () {
      final code = ContactCode.encode(name: 'Ana', identity: ana.publicIdentity);
      expect(code.length, lessThan(160));
      final seeds = base64Url.encode(ana.exportSeeds()).replaceAll('=', '');
      expect(code.contains(seeds.substring(0, 20)), isFalse);
    });

    test('keeps unicode names and trims long ones', () async {
      final c1 = await ContactCode.parse(
          ContactCode.encode(name: '  Ștefan   Țepeș 🔥 ', identity: ana.publicIdentity));
      expect(c1.name, 'Ștefan Țepeș 🔥');
      final c2 = await ContactCode.parse(
          ContactCode.encode(name: 'x' * 100, identity: ana.publicIdentity));
      expect(c2.name.length, ContactCode.maxNameLength);
      final c3 = await ContactCode.parse(
          ContactCode.encode(name: '   ', identity: ana.publicIdentity));
      expect(c3.name, 'Prieten');
    });

    test('rejects anything that is not a valid v1 code', () async {
      final good = ContactCode.encode(name: 'Ana', identity: ana.publicIdentity);
      final bad = [
        '',
        'hello',
        'https://example.com/?x=1',
        good.replaceFirst('crowdhops://friend', 'crowdhops://join'),
        good.replaceFirst('v=1', 'v=2'),
        good.replaceFirst(RegExp(r'x=[^&]+'), 'x=AAAA'),
        good.replaceFirst(RegExp(r'&s=[^&]+'), ''),
        good.replaceFirst(RegExp(r'x=[^&]+'), 'x=!!!notbase64!!!'),
      ];
      for (final b in bad) {
        await expectLater(ContactCode.parse(b), throwsFormatException,
            reason: b);
      }
    });
  });

  group('safetyCode', () {
    test('is the same on both phones and differs per pair', () async {
      final a = (await Identity.generate()).publicIdentity;
      final b = (await Identity.generate()).publicIdentity;
      final c = (await Identity.generate()).publicIdentity;
      final ab = await safetyCode(a, b);
      expect(await safetyCode(b, a), ab);
      expect(ab, matches(RegExp(r'^\d{4} \d{4}$')));
      expect(await safetyCode(a, c), isNot(ab));
    });
  });

  group('KeyVault contacts', () {
    test('saves, loads and removes', () async {
      final store = MemorySecretStore();
      final vault = KeyVault(store);
      final id = await Identity.generate();
      final contact = Contact(name: 'Ana', identity: id.publicIdentity);
      await vault.saveContact(contact);
      await vault.saveContact(contact); // idempotent

      final loaded = await KeyVault(store).loadContacts();
      expect(loaded, hasLength(1));
      expect(loaded.single.name, 'Ana');
      expect(loaded.single.identity.dhPublicKey, id.publicIdentity.dhPublicKey);

      await vault.removeContact(contact.id);
      expect(await vault.loadContacts(), isEmpty);
    });

    test('skips a corrupted entry', () async {
      final store = MemorySecretStore()
        ..values[KeyVault.contactsKey] = jsonEncode({
          'c-bad': {'n': 'X', 'x': 'AAAA', 's': 'AAAA'},
        });
      expect(await KeyVault(store).loadContacts(), isEmpty);
    });
  });

  group('two phones exchanging QR codes', () {
    test('scan both ways: friends on both sides, same safety code', () async {
      final ana = Phone();
      final bob = Phone();

      final r1 = await bob.service.addFriendFromCode(await ana.service.myContactCode());
      final r2 = await ana.service.addFriendFromCode(await bob.service.myContactCode());

      expect(r1.name, 'Andrei Popescu'); // mock profile name
      expect(r1.alreadyKnown, isFalse);
      expect(r1.safetyCode, r2.safetyCode);
      expect(bob.service.snapshot.friends.any((f) => f.id == r1.friendId), isTrue);
      expect(
        bob.service.snapshot.conversations.any((c) => c.id == 'dm:${r1.friendId}'),
        isTrue,
      );
      ana.service.dispose();
      bob.service.dispose();
    });

    test('keys from the QR code really encrypt between the phones', () async {
      final ana = Phone();
      final bob = Phone();
      final anaContact = await ContactCode.parse(await ana.service.myContactCode());
      final bobContact = await ContactCode.parse(await bob.service.myContactCode());

      // Ana's phone seals to the key it scanned from Bob's QR code...
      final packet = await DmCipher(await ana.identity()).seal(
        recipient: bobContact.identity,
        plaintext: utf8.encode('Sunt la intrare'),
      );
      // ...and Bob's phone opens it with the key it scanned from Ana's.
      final opened =
          await DmCipher(await bob.identity()).open(packet, [anaContact.identity]);
      expect(opened?.text, 'Sunt la intrare');
      ana.service.dispose();
      bob.service.dispose();
    });

    test('rejects your own code and invalid codes', () async {
      final ana = Phone();
      await expectLater(
        ana.service.addFriendFromCode(await ana.service.myContactCode()),
        throwsFormatException,
      );
      await expectLater(
          ana.service.addFriendFromCode('crowdhops://friend?v=1'),
          throwsFormatException);
      ana.service.dispose();
    });

    test('scanning twice does not duplicate the friend', () async {
      final ana = Phone();
      final bob = Phone();
      final code = await ana.service.myContactCode();
      await bob.service.addFriendFromCode(code);
      final again = await bob.service.addFriendFromCode(code);
      expect(again.alreadyKnown, isTrue);
      expect(
        bob.service.snapshot.friends.where((f) => f.id == again.friendId),
        hasLength(1),
      );
      ana.service.dispose();
      bob.service.dispose();
    });

    test('DM to a scanned friend is sealed to their key; relays cannot read',
        () async {
      final ana = Phone();
      final bob = Phone();
      final r = await bob.service.addFriendFromCode(await ana.service.myContactCode());
      bob.service.sendMessage('dm:${r.friendId}', 'Salut Ana');
      await bob.service.idle;

      final m = bob.service.snapshot.messages
          .lastWhere((m) => m.conversationId == 'dm:${r.friendId}');
      expect(m.text, 'Salut Ana');
      expect(m.encryptedE2EE, isTrue);
      final relays = m.wireTrace.where((h) => h.role == HopRole.relay);
      expect(relays, isNotEmpty);
      expect(relays.every((h) => !h.canRead), isTrue);
      // Ana's phone is real, not simulated: no fake "decrypted" step.
      expect(m.wireTrace.any((h) => h.role == HopRole.recipient), isFalse);
      ana.service.dispose();
      bob.service.dispose();
    });

    test('scanned friends survive a restart', () async {
      final ana = Phone();
      final bob = Phone();
      final r = await bob.service.addFriendFromCode(await ana.service.myContactCode());
      bob.service.dispose();

      final restarted =
          MockMeshService(autoTick: false, keyVault: KeyVault(bob.store));
      await restarted.cryptoSim;
      expect(restarted.snapshot.friends.any((f) => f.id == r.friendId), isTrue);
      expect(restarted.snapshot.friends.firstWhere((f) => f.id == r.friendId).name,
          'Andrei Popescu');
      ana.service.dispose();
      restarted.dispose();
    });
  });

  group('FriendQrSheet', () {
    testWidgets('shows my QR code, then adds a pasted code', (tester) async {
      final me = Phone();
      final friend = Phone();
      final friendCode =
          (await tester.runAsync(() => friend.service.myContactCode()))!;
      // Let the identity load before the sheet asks for it.
      await tester.runAsync(() => me.service.cryptoSim);

      String? openedChat;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: FriendQrSheet(
            service: me.service,
            l10n: const L10n(AppLanguage.en),
            onOpenChat: (id) => openedChat = id,
            enableCamera: false,
          ),
        ),
      ));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
      expect(find.byType(QrImageView), findsOneWidget);

      await tester.tap(find.text('Scan'));
      await tester.pump();
      await tester.enterText(find.byType(TextField), friendCode);
      await tester.tap(find.text('Add'));
      await tester.runAsync(() => me.service.idle);
      for (var i = 0; i < 5 && find.text('Safety code').evaluate().isEmpty; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }

      expect(find.text('Andrei Popescu was added'), findsOneWidget);
      expect(find.text('Safety code'), findsOneWidget);
      expect(openedChat, isNull);

      me.service.dispose();
      friend.service.dispose();
    });
  });
}
