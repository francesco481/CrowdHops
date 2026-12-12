import 'dart:convert';

import 'package:crowdhops/crypto/key_vault.dart';
import 'package:crowdhops/crypto/squad_cipher.dart';
import 'package:crowdhops/services/mock_mesh_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('KeyVault', () {
    test('creates the identity once, then loads the same keys', () async {
      final store = MemorySecretStore();
      final first = await KeyVault(store).loadOrCreateIdentity();
      expect(store.values.containsKey(KeyVault.identityKey), isTrue);

      final again = await KeyVault(store).loadOrCreateIdentity();
      expect(again.publicIdentity.dhPublicKey,
          first.publicIdentity.dhPublicKey);
      expect(again.publicIdentity.signPublicKey,
          first.publicIdentity.signPublicKey);
    });

    test('stores exactly the 64 seed bytes', () async {
      final store = MemorySecretStore();
      await KeyVault(store).loadOrCreateIdentity();
      expect(base64Decode(store.values[KeyVault.identityKey]!).length, 64);
    });

    test('replaces an unreadable identity with a new saved one', () async {
      final store = MemorySecretStore()
        ..values[KeyVault.identityKey] = 'not base64 !!';
      final id = await KeyVault(store).loadOrCreateIdentity();
      final reloaded = await KeyVault(store).loadOrCreateIdentity();
      expect(reloaded.publicIdentity.dhPublicKey, id.publicIdentity.dhPublicKey);
    });

    test('saves, loads and removes squad keys', () async {
      final store = MemorySecretStore();
      final vault = KeyVault(store);
      final a = await SquadKey.generate();
      final b = await SquadKey.generate();
      await vault.saveSquad('group:a', a);
      await vault.saveSquad('group:b', b);

      final loaded = await KeyVault(store).loadSquads();
      expect(loaded.keys, unorderedEquals(['group:a', 'group:b']));
      expect(loaded['group:a']!.rootKey, a.rootKey);
      expect(loaded['group:a']!.groupTag, a.groupTag);

      await vault.removeSquad('group:a');
      expect((await vault.loadSquads()).keys, ['group:b']);
    });

    test('skips a corrupted squad entry and keeps the rest', () async {
      final good = await SquadKey.generate();
      final store = MemorySecretStore()
        ..values[KeyVault.squadsKey] = jsonEncode({
          'group:good': base64Encode(good.rootKey),
          'group:bad': base64Encode([1, 2, 3]),
        });
      final loaded = await KeyVault(store).loadSquads();
      expect(loaded.keys, ['group:good']);
    });

    test('wipe gives the device a new identity', () async {
      final store = MemorySecretStore();
      final vault = KeyVault(store);
      final before = await vault.loadOrCreateIdentity();
      await vault.wipe();
      final after = await vault.loadOrCreateIdentity();
      expect(after.publicIdentity.dhPublicKey,
          isNot(before.publicIdentity.dhPublicKey));
    });

    test('works through flutter_secure_storage', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final first = await KeyVault(SecureSecretStore()).loadOrCreateIdentity();
      final again = await KeyVault(SecureSecretStore()).loadOrCreateIdentity();
      expect(again.publicIdentity.dhPublicKey,
          first.publicIdentity.dhPublicKey);
    });
  });

  group('MockMeshService with a KeyVault', () {
    test('keeps the same identity and squad keys across restarts', () async {
      final store = MemorySecretStore();

      final s1 = MockMeshService(autoTick: false, keyVault: KeyVault(store));
      s1.sendSquadMessage('salut');
      await s1.idle;
      final sim1 = await s1.cryptoSim;
      final me1 = sim1.publicIdentityOf('me-local');
      final squad1 = await sim1.squadKeyFor('group:squad-bp42');
      s1.dispose();

      final s2 = MockMeshService(autoTick: false, keyVault: KeyVault(store));
      final sim2 = await s2.cryptoSim;
      expect(sim2.publicIdentityOf('me-local').dhPublicKey, me1.dhPublicKey);
      expect((await sim2.squadKeyFor('group:squad-bp42')).rootKey,
          squad1.rootKey);
      s2.dispose();
    });

    test('a new group gets a saved squad key', () async {
      final store = MemorySecretStore();
      final s = MockMeshService(autoTick: false, keyVault: KeyVault(store));
      final id = s.createGroup('Plaja');
      await s.idle;
      expect((await KeyVault(store).loadSquads()).keys, contains(id));
      s.dispose();
    });
  });
}
