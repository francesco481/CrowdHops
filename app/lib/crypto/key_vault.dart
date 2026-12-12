import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'contact_code.dart';
import 'identity.dart';
import 'squad_cipher.dart';

/// Minimal string key-value store for secrets, so tests can swap in memory.
abstract class SecretStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

/// Platform secure storage: Keychain on iOS/macOS, Keystore-backed
/// encryption on Android, WebCrypto + localStorage on web.
class SecureSecretStore implements SecretStore {
  SecureSecretStore([FlutterSecureStorage? storage])
      : _storage = storage ??
            const FlutterSecureStorage(
              // Readable after the first unlock, so background BLE can still
              // decrypt while the phone is locked. "this_device" keeps the
              // keys out of iCloud backups and off other devices.
              iOptions: IOSOptions(
                accessibility: KeychainAccessibility.first_unlock_this_device,
              ),
              mOptions: MacOsOptions(
                accessibility: KeychainAccessibility.first_unlock_this_device,
              ),
            );

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

/// Keeps secrets in memory only: for tests, and when no storage is wanted.
class MemorySecretStore implements SecretStore {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

/// Loads and saves this device's identity and its squad keys.
class KeyVault {
  KeyVault(this._store);

  final SecretStore _store;

  static const identityKey = 'crowdhops.identity.v1';
  static const squadsKey = 'crowdhops.squads.v1';
  static const contactsKey = 'crowdhops.contacts.v1';

  /// Returns the saved identity, or creates and saves a new one on first run.
  ///
  /// If the saved value is unreadable, a new identity replaces it: the user
  /// must then re-share their QR code with friends.
  Future<Identity> loadOrCreateIdentity() async {
    final saved = await _store.read(identityKey);
    if (saved != null) {
      try {
        return await Identity.importSeeds(base64Decode(saved));
      } on Object catch (e) {
        debugPrint('CrowdHops: saved identity unreadable ($e); creating a new one');
      }
    }
    final identity = await Identity.generate();
    await _store.write(identityKey, base64Encode(identity.exportSeeds()));
    return identity;
  }

  // Each squad entry is {"k": base64 root key, "n": group name}. Entries
  // saved as a bare base64 string (first version) are still read.

  /// Squad keys by conversation id. Unreadable entries are skipped.
  Future<Map<String, SquadKey>> loadSquads() async {
    final squads = <String, SquadKey>{};
    for (final entry in (await _readJsonMap(squadsKey)).entries) {
      try {
        final v = entry.value;
        final root = v is String ? v : (v as Map<String, dynamic>)['k'] as String;
        squads[entry.key] = await SquadKey.fromRootKey(base64Decode(root));
      } on Object catch (e) {
        debugPrint('CrowdHops: skipping squad key ${entry.key} ($e)');
      }
    }
    return squads;
  }

  /// Group names by conversation id, for groups saved with a name.
  Future<Map<String, String>> loadSquadNames() async {
    final names = <String, String>{};
    for (final entry in (await _readJsonMap(squadsKey)).entries) {
      final v = entry.value;
      if (v is Map<String, dynamic> && v['n'] is String) {
        names[entry.key] = v['n'] as String;
      }
    }
    return names;
  }

  Future<void> saveSquad(String conversationId, SquadKey squad,
      {String? name}) async {
    final current = await _readJsonMap(squadsKey);
    current[conversationId] = {
      'k': base64Encode(squad.rootKey),
      if (name != null) 'n': name,
    };
    await _store.write(squadsKey, jsonEncode(current));
  }

  Future<void> removeSquad(String conversationId) async {
    final current = await _readJsonMap(squadsKey);
    if (current.remove(conversationId) == null) return;
    await _store.write(squadsKey, jsonEncode(current));
  }

  /// Friends added by QR scan. Unreadable entries are skipped.
  Future<List<Contact>> loadContacts() async {
    final contacts = <Contact>[];
    for (final entry in (await _readJsonMap(contactsKey)).entries) {
      try {
        final c = entry.value as Map<String, dynamic>;
        contacts.add(Contact(
          name: c['n'] as String,
          identity: await PublicIdentity.fromKeys(
            dhPublicKey: base64Decode(c['x'] as String),
            signPublicKey: base64Decode(c['s'] as String),
          ),
        ));
      } on Object catch (e) {
        debugPrint('CrowdHops: skipping contact ${entry.key} ($e)');
      }
    }
    return contacts;
  }

  /// Saves or updates [contact] (keyed by its id).
  Future<void> saveContact(Contact contact) async {
    final current = await _readJsonMap(contactsKey);
    current[contact.id] = {
      'n': contact.name,
      'x': base64Encode(contact.identity.dhPublicKey),
      's': base64Encode(contact.identity.signPublicKey),
    };
    await _store.write(contactsKey, jsonEncode(current));
  }

  Future<void> removeContact(String contactId) async {
    final current = await _readJsonMap(contactsKey);
    if (current.remove(contactId) == null) return;
    await _store.write(contactsKey, jsonEncode(current));
  }

  /// Deletes every key and contact: a new identity on next load.
  Future<void> wipe() async {
    await _store.delete(identityKey);
    await _store.delete(squadsKey);
    await _store.delete(contactsKey);
  }

  Future<Map<String, dynamic>> _readJsonMap(String key) async {
    final raw = await _store.read(key);
    if (raw == null) return {};
    try {
      return jsonDecode(raw) as Map<String, dynamic>;
    } on Object catch (e) {
      debugPrint('CrowdHops: saved $key unreadable ($e)');
      return {};
    }
  }
}
