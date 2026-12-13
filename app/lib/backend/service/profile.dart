part of '../local_mesh_service.dart';

/// The user's own profile and device: first-run name, renaming (which
/// rotates every key), disconnecting from everyone, battery and settings.
mixin _Profile on _ServiceState, _Zones, _Identity, _Outbound, _Positions, _Messages, _Friends, _Groups {
  @override
  void toggleAutoBatterySaver() {
    _snapshot = _copySnapshot(
      me: _snapshot.me.copyWith(autoBatterySaver: !_snapshot.me.autoBatterySaver),
    );
    notifyListeners();
    if (_initialized) unawaited(_persistIdentity());
  }

  @override
  void setLanguage(AppLanguage language) {
    if (_snapshot.me.language == language) return;
    _snapshot = _copySnapshot(me: _snapshot.me.copyWith(language: language));
    notifyListeners();
    if (_initialized) unawaited(_persistIdentity());
  }

  @override
  void completeOnboarding({required String firstName, required String lastName}) {
    final cleanFirst = firstName.trim();
    final cleanLast = lastName.trim();
    if (cleanFirst.isEmpty || cleanLast.isEmpty) return;

    _snapshot = _copySnapshot(
      me: _snapshot.me.copyWith(
        firstName: cleanFirst,
        lastName: cleanLast,
        needsOnboarding: false,
      ),
    );
    notifyListeners();
    if (_initialized) {
      unawaited(_persistIdentity());
      unawaited(_publishLocalBeacon());
      if (_transport.isNativeHardware) {
        unawaited(_startHardwareAfterOnboarding());
      }
    }
  }

  Future<void> _startHardwareAfterOnboarding() async {
    if (_disposed || !_initialized) return;
    await _transport.requestPermissions();
    if (_disposed) return;
    await _transport.start(displayName: _snapshot.me.fullName);
    await _publishLocalBeacon();
  }

  @override
  void disconnectAllFriends() {
    final groupIds = _snapshot.conversations
        .where((c) => c.kind == ConversationKind.group)
        .map((c) => c.id)
        .toList();
    if (_snapshot.friends.isEmpty && groupIds.isEmpty) return;

    final hadFriends = _snapshot.friends.isNotEmpty;
    final oldKp = _myKeyPair;
    final oldPub = Uint8List.fromList(_myPubKey);
    final oldSenderKeyId = Uint8List.fromList(_mySenderKeyId);
    final contactIds = [
      for (final c in _qrContacts.values) c.id,
      ..._qrContacts.keys,
    ];
    final officialOnly = _snapshot.conversations
        .where((c) => c.id == 'channel:official')
        .toList();
    _qrContacts.clear();
    _friendPubKeys.clear();
    _groupSquadKeys.clear();
    _knownPeerNames.clear();
    _rekeyEpoch++;
    _router.resetAllState();

    _snapshot = _copySnapshot(
      friends: const [],
      conversations: officialOnly,
      messages: _snapshot.messages
          .where((m) => m.conversationId == 'channel:official')
          .toList(),
      notifications: const [],
      clearBanner: true,
      clearMeeting: true,
      telemetry: _snapshot.telemetry.copyWith(seenCacheSize: 0),
    );
    notifyListeners();
    unawaited(
      _disconnectAllPersistenceAsync(
        contactIds: contactIds,
        groupIds: groupIds,
        hadFriends: hadFriends,
        signingKeyPair: oldKp,
        senderPublicKey: oldPub,
        senderKeyId: oldSenderKeyId,
      ),
    );
  }

  Future<void> _disconnectAllPersistenceAsync({
    required List<String> contactIds,
    required List<String> groupIds,
    required bool hadFriends,
    required SimpleKeyPair? signingKeyPair,
    required Uint8List senderPublicKey,
    required Uint8List senderKeyId,
  }) async {
    if (hadFriends) {
      await _broadcastSignedUnfriend(
        targetKeyId: null,
        signingKeyPair: signingKeyPair,
        senderKeyId: senderKeyId,
      );
    }
    for (final gid in groupIds) {
      await _broadcastSignedGroupLeave(
        conversationId: gid,
        signingKeyPair: signingKeyPair,
        senderPublicKey: senderPublicKey,
        senderKeyId: senderKeyId,
      );
    }
    for (final id in contactIds) {
      try {
        await _keyVault.removeContact(id);
      } on Object catch (_) {}
    }
    for (final gid in groupIds) {
      try {
        await _keyVault.removeSquad(gid);
      } on Object catch (_) {}
    }
    if (_initialized && !_disposed) {
      await _store.wipeAllHistoryAndKeys();
      for (final c in _snapshot.conversations) {
        await _store.upsertConversation(c);
      }
    }
  }

  @override
  void updateProfile({required String firstName, required String lastName}) {
    final cleanFirst =
        firstName.trim().isEmpty ? _snapshot.me.firstName : firstName.trim();
    final cleanLast =
        lastName.trim().isEmpty ? _snapshot.me.lastName : lastName.trim();
    if (cleanFirst.isEmpty || cleanLast.isEmpty) return;
    if (cleanFirst == _snapshot.me.firstName &&
        cleanLast == _snapshot.me.lastName &&
        !_snapshot.me.needsOnboarding) {
      return;
    }

    // Capture old signing identity & connections so we can notify friends
    // and groups BEFORE rotating our keys.
    final hadFriends = _snapshot.friends.isNotEmpty;
    final oldGroupIds = _snapshot.conversations
        .where((c) => c.kind == ConversationKind.group)
        .map((c) => c.id)
        .toList();
    final oldKp = _myKeyPair;
    final oldPub = Uint8List.fromList(_myPubKey);
    final oldSenderKeyId = Uint8List.fromList(_mySenderKeyId);

    final officialOnly = _snapshot.conversations
        .where((c) => c.id == 'channel:official')
        .toList();
    _qrContacts.clear();
    _friendPubKeys.clear();
    _groupSquadKeys.clear();
    _knownPeerNames.clear();
    _squadRootKey = _crypto.randomBytes(32);
    _rekeyEpoch++;
    final rekeyEpoch = _rekeyEpoch;
    _positionThrottle.reset();
    _router.resetAllState();

    _snapshot = _copySnapshot(
      me: _snapshot.me.copyWith(
        firstName: cleanFirst,
        lastName: cleanLast,
        needsOnboarding: false,
      ),
      friends: const [],
      conversations: officialOnly,
      messages: const [],
      notifications: const [],
      clearBanner: true,
      clearMeeting: true,
      sos: const SosState(active: false),
      telemetry: _snapshot.telemetry.copyWith(seenCacheSize: 0),
    );
    notifyListeners();
    if (_initialized) {
      unawaited(
        _burnAndRekeyAsync(
          cleanFirst,
          cleanLast,
          epoch: rekeyEpoch,
          hadFriends: hadFriends,
          oldGroupIds: oldGroupIds,
          oldSigningKeyPair: oldKp,
          oldPublicKey: oldPub,
          oldSenderKeyId: oldSenderKeyId,
        ),
      );
    }
  }

  Future<void> _burnAndRekeyAsync(
    String firstName,
    String lastName, {
    required int epoch,
    bool hadFriends = false,
    List<String> oldGroupIds = const [],
    SimpleKeyPair? oldSigningKeyPair,
    Uint8List? oldPublicKey,
    Uint8List? oldSenderKeyId,
  }) async {
    // 1. Broadcast signed unfriend + groupLeave using OLD identity BEFORE wiping keys,
    // so previous friends drop us from their friends list & groups!
    if (hadFriends && oldSigningKeyPair != null && oldSenderKeyId != null) {
      await _broadcastSignedUnfriend(
        targetKeyId: null,
        signingKeyPair: oldSigningKeyPair,
        senderKeyId: oldSenderKeyId,
      );
    }
    if (oldSigningKeyPair != null &&
        oldPublicKey != null &&
        oldSenderKeyId != null) {
      for (final gid in oldGroupIds) {
        await _broadcastSignedGroupLeave(
          conversationId: gid,
          signingKeyPair: oldSigningKeyPair,
          senderPublicKey: oldPublicKey,
          senderKeyId: oldSenderKeyId,
        );
      }
    }
    if (_disposed) return;
    final newSeed = _crypto.randomBytes(32);
    final newKp = await _crypto.keyPairFromSeed(newSeed);
    final newPub = await _crypto.publicKeyBytes(newKp);
    final newKeyId = await _crypto.computeSenderKeyId(newPub);
    final newSquadKey = _crypto.randomBytes(32);
    if (_disposed || epoch != _rekeyEpoch) return;
    final keyHex = WireCodec.bytesToHex(newKeyId);
    final newUserId = 'me-$keyHex';
    final newSquadCode =
        'BP26-NEON-${WireCodec.bytesToHex(newKeyId.sublist(0, 2)).toUpperCase()}';

    _myIdentitySeed = newSeed;
    _myKeyPair = newKp;
    _myPubKey = newPub;
    _mySenderKeyId = newKeyId;
    _squadRootKey = newSquadKey;
    _qrContacts.clear();
    _groupSquadKeys.clear();
    _lastPositionSec.clear();
    _e2eeIdentity = null;
    _e2eeInitFuture = null;
    try {
      await _keyVault.wipe();
    } on Object catch (_) {}
    _e2eeIdentity = await _deriveQrIdentityFromSeed();
    _dmCipher = DmCipher(_e2eeIdentity!);

    await _store.wipeAllHistoryAndKeys();
    for (final c in _snapshot.conversations) {
      await _store.upsertConversation(c);
    }

    final newEphem = await _crypto.computeEphemeralNodeId(_myIdentitySeed, _unixSec);

    _snapshot = _copySnapshot(
      me: LocalUserState(
        id: newUserId,
        firstName: firstName,
        lastName: lastName,
        delta: _snapshot.me.delta,
        headingDeg: _snapshot.me.headingDeg,
        ghostMode: _snapshot.me.ghostMode,
        autoBatterySaver: _snapshot.me.autoBatterySaver,
        notificationsEnabled: _snapshot.me.notificationsEnabled,
        language: _snapshot.me.language,
        flashSyncActive: _snapshot.me.flashSyncActive,
        flashHue: _snapshot.me.flashHue,
        squadCode: newSquadCode,
        medicalCard: _snapshot.me.medicalCard,
      ),
      telemetry: _snapshot.telemetry.copyWith(
        ephemeralIdHex: WireCodec.bytesToHex(newEphem),
        seenCacheSize: 0,
      ),
    );
    await _persistIdentity();
    await _publishLocalBeacon();
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void setBatteryPct(int pct) {
    final clamped = pct.clamp(0, 100);
    final prevRole = _snapshot.telemetry.relayRole;
    final nextRole = _snapshot.me.autoBatterySaver
        ? computeRelayRole(
            clamped,
            _snapshot.telemetry.isCharging,
            prevRole,
          )
        : RelayRole.relay;
    _snapshot = _copySnapshot(
      telemetry: _snapshot.telemetry.copyWith(
        batteryPct: clamped,
        relayRole: nextRole,
      ),
    );
    notifyListeners();
    if (_initialized) {
      unawaited(_publishLocalBeacon());
      // Entering Last Breath (<= 15%): send final position immediately before battery dies.
      if (nextRole == RelayRole.lastBreath &&
          prevRole != RelayRole.lastBreath) {
        unawaited(flushLastKnownLocation());
      }
    }
  }

  @override
  void setCharging(bool charging) {
    final nextRole = _snapshot.me.autoBatterySaver
        ? computeRelayRole(
            _snapshot.telemetry.batteryPct,
            charging,
            _snapshot.telemetry.relayRole,
          )
        : RelayRole.relay;
    _snapshot = _copySnapshot(
      telemetry: _snapshot.telemetry.copyWith(
        isCharging: charging,
        relayRole: nextRole,
      ),
    );
    notifyListeners();
    if (_initialized) unawaited(_publishLocalBeacon());
  }
}
