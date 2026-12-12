part of '../local_mesh_service.dart';

/// This phone's long-term identity for end-to-end encryption, and the
/// friends' and groups' keys restored from secure storage.
mixin _Identity on _ServiceState {
  Future<Identity> _ensureE2eeReady() {
    if (_e2eeIdentity != null) return Future.value(_e2eeIdentity!);
    return _e2eeInitFuture ??= _initE2eeVault();
  }

  Future<Identity> _initE2eeVault() async {
    final identity = await _deriveQrIdentityFromSeed();
    var savedContacts = const <Contact>[];
    var savedSquads = const <String, SquadKey>{};
    var savedSquadNames = const <String, String>{};
    try {
      savedContacts = await _keyVault.loadContacts();
      savedSquads = await _keyVault.loadSquads();
      savedSquadNames = await _keyVault.loadSquadNames();
    } on Object catch (e) {
      debugPrint('CrowdHops: secure storage unavailable ($e); using local store only');
    }

    _e2eeIdentity = identity;
    _dmCipher = DmCipher(identity);
    if (_snapshot.conversations.any((c) => c.id == 'group:squad-bp42')) {
      _groupSquadKeys['group:squad-bp42'] ??=
          await SquadKey.fromRootKey(_squadRootKey);
    }
    _groupSquadKeys.addAll(savedSquads);

    var changed = false;
    var nextFriends = [..._snapshot.friends];
    var nextConvs = [..._snapshot.conversations];
    final l10n = L10n(_snapshot.me.language);

    for (final c in savedContacts) {
      final keyIdHex = c.identity.keyIdHex;
      final friendId = 'f-$keyIdHex';
      _qrContacts[keyIdHex] = c;
      _friendPubKeys[keyIdHex] = c.identity.signPublicKey;
      if (!nextFriends.any((f) => f.id == friendId || f.id == c.id)) {
        final initials = _initials(c.name);
        nextFriends.add(
          FriendNode(
            id: friendId,
            name: c.name,
            ephemeralIdHex: keyIdHex,
            delta: _snapshot.me.delta,
            batteryPct: 100,
            lastSeenAt: DateTime.now(),
            hops: 0,
            rssi: -55,
            isLostPhone: false,
            flashSyncActive: false,
            flashHue: 155,
            quickStatus: l10n.addedByQr,
          ),
        );
        if (!nextConvs.any((conv) => conv.id == 'dm:$friendId')) {
          nextConvs.add(
            Conversation(
              id: 'dm:$friendId',
              kind: ConversationKind.dm,
              title: c.name,
              subtitle: 'DM · E2EE',
              avatarText: initials.isEmpty ? '?' : initials,
              unreadCount: 0,
              friendId: friendId,
            ),
          );
        }
        changed = true;
      }
    }

    for (final entry in savedSquads.entries) {
      if (!nextConvs.any((c) => c.id == entry.key)) {
        final name = savedSquadNames[entry.key] ?? 'Grup';
        final initials = _initials(name);
        nextConvs = [
          Conversation(
            id: entry.key,
            kind: ConversationKind.group,
            title: name,
            subtitle: 'Grup privat · E2EE',
            avatarText: initials.isEmpty ? 'GR' : initials,
            unreadCount: 0,
          ),
          ...nextConvs,
        ];
        changed = true;
      }
    }

    if (changed && !_disposed) {
      _snapshot = _copySnapshot(friends: nextFriends, conversations: nextConvs);
      notifyListeners();
    }
    return identity;
  }

  /// This device's identity in the form the QR screens use. The Ed25519 key
  /// is the existing signing key; the X25519 key (for DMs) is derived from
  /// the same identity seed, so no second secret needs storing.
  Future<Identity> _deriveQrIdentityFromSeed() async {
    final dhSeed = await Hkdf(hmac: Hmac.sha256(), outputLength: 32)
        .deriveKey(
          secretKey: SecretKey(_myIdentitySeed),
          nonce: const <int>[],
          info: utf8.encode('crowdhops-x25519-from-identity-v1'),
        )
        .then((k) => k.extractBytes());
    return Identity.fromSeeds(dhSeed: dhSeed, signSeed: _myIdentitySeed);
  }

  Future<Identity> _qrIdentity() async {
    await initialize();
    return _deriveQrIdentityFromSeed();
  }
}
