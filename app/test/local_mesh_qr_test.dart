import 'dart:io';

import 'package:crowdhops/backend/crypto/mesh_crypto.dart';
import 'package:crowdhops/backend/local_mesh_service.dart';
import 'package:crowdhops/backend/storage/local_store.dart';
import 'package:crowdhops/backend/transport/loopback_sim_transport.dart';
import 'package:crowdhops/crypto/contact_code.dart';
import 'package:crowdhops/crypto/group_invite.dart';
import 'package:crowdhops/crypto/key_vault.dart';
import 'package:crowdhops/crypto/squad_cipher.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// One phone running the real mini-backend service, with its own database.
Future<LocalMeshService> phone(Directory dir, String name) async {
  final crypto = MeshCrypto();
  final service = LocalMeshService(
    crypto: crypto,
    transport: LoopbackSimTransport(
      crypto: crypto,
      squadRootKey: kDefaultSquadRootKey,
      autoTick: false,
    ),
    storeFactory: () async => SqliteMeshStore(
      factory: databaseFactoryFfi,
      dbPath: '${dir.path}/$name.db',
    ),
    autoTick: false,
    keyVault: KeyVault(MemorySecretStore()),
    initialSquadKey: kDefaultSquadRootKey,
  );
  await service.initialize();
  return service;
}

void main() {
  sqfliteFfiInit();
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('crowdhops_qr_'));
  tearDown(() async {
    // dispose() closes SQLite in the background; on Windows an open file
    // cannot be deleted, so give it a moment and clean up best-effort.
    await Future<void>.delayed(const Duration(milliseconds: 100));
    try {
      dir.deleteSync(recursive: true);
    } on FileSystemException {
      // left for the OS temp cleanup
    }
  });

  test('QR friend codes line up with the mini-backend identity', () async {
    final ana = await phone(dir, 'ana');
    final bob = await phone(dir, 'bob');

    final anaCode = await ContactCode.parse(await ana.myContactCode());
    // Our key id is the mini-backend senderKeyId: its user id is me-<keyId>.
    expect(ana.snapshot.me.id, 'me-${anaCode.identity.keyIdHex}');

    final r1 = await bob.addFriendFromCode(await ana.myContactCode());
    final r2 = await ana.addFriendFromCode(await bob.myContactCode());
    expect(r1.friendId, 'f-${anaCode.identity.keyIdHex}');
    expect(r1.safetyCode, r2.safetyCode);
    expect(bob.snapshot.friends.any((f) => f.id == r1.friendId), isTrue);
    expect(bob.snapshot.conversations.any((c) => c.id == 'dm:${r1.friendId}'),
        isTrue);

    await expectLater(
        ana.addFriendFromCode(await ana.myContactCode()), throwsFormatException);
    ana.dispose();
    bob.dispose();
  });

  test('group invite carries the squad key; joining adopts it', () async {
    final ana = await phone(dir, 'ana');
    final bob = await phone(dir, 'bob');

    // Same default key on both phones: already in the group.
    final same = await bob.joinGroupFromCode(
        await ana.groupInviteCode('group:squad-bp42'));
    expect(same.alreadyMember, isTrue);

    final fresh = await SquadKey.generate();
    final joined = await bob.joinGroupFromCode(
        GroupInviteCode.encode(name: 'Plaja', squad: fresh));
    expect(joined.alreadyMember, isFalse);
    final bobInvite =
        await GroupInviteCode.parse(await bob.groupInviteCode(joined.conversationId));
    expect(bobInvite.squad.rootKey, fresh.rootKey);

    await expectLater(ana.groupInviteCode('channel:official'), throwsArgumentError);
    ana.dispose();
    bob.dispose();
  });
}
