part of '../local_mesh_service.dart';

/// Friends: the QR code exchange, the one-scan friend request, and what
/// happens when a friend disconnects.
mixin _Friends on _ServiceState, _Zones, _Identity, _Outbound, _Positions {
  @override
  Future<String> myContactCode() async {
    final me = await _qrIdentity();
    return ContactCode.encode(
      name: _snapshot.me.fullName,
      identity: me.publicIdentity,
    );
  }

  @override
  Future<FriendAddResult> addFriendFromCode(String code) async {
    final contact = await ContactCode.parse(code);
    final me = await _qrIdentity();
    if (constantTimeEquals(
        contact.identity.signPublicKey, me.publicIdentity.signPublicKey)) {
      throw const FormatException('This is your own code');
    }
    final keyIdHex = contact.identity.keyIdHex;
    final friendId = 'f-$keyIdHex';
    final alreadyKnown = _snapshot.friends.any((f) => f.id == friendId);

    _qrContacts[keyIdHex] = contact;
    try {
      await _keyVault.saveContact(contact);
    } on Object catch (e) {
      debugPrint('CrowdHops: could not save contact ($e)');
    }
    await _registerFriend(
        keyIdHex, contact.name, contact.identity.signPublicKey);

    // 1-scan handshake: broadcast our public keys + name addressed to the
    // scanned peer so they get a popup with the same 8-digit safety code.
    if (_initialized) {
      final hsPayload = WireCodec.encodeFriendHandshakePayload(
        targetKeyId: contact.identity.keyId,
        senderDhPub: me.publicIdentity.dhPublicKey,
        senderSignPub: me.publicIdentity.signPublicKey,
        senderName: _snapshot.me.fullName,
      );
      final hsPacket = WireMeshPacket(
        type: PacketType.friendHandshake,
        priority: QoSPriority.highP1,
        ttl: 4,
        hopCount: 0,
        msgIdBytes: _crypto.randomBytes(8),
        senderKeyId: me.publicIdentity.keyId,
        timestampSec: _unixSec,
        geoHint: _hiddenGeo,
        payload: hsPayload,
      );
      await _queueAndSendWirePacket(hsPacket);
    }

    return FriendAddResult(
      friendId: friendId,
      name: contact.name,
      alreadyKnown: alreadyKnown,
      safetyCode: await safetyCode(me.publicIdentity, contact.identity),
    );
  }

  @override
  Future<void> acceptFriendRequest(String contactId) async {
    final req = _snapshot.pendingFriendRequests
        .where((r) => r.contactId == contactId)
        .firstOrNull;
    if (req == null) return;
    final id = await PublicIdentity.fromKeys(
      dhPublicKey: req.dhPublicKey,
      signPublicKey: req.signPublicKey,
    );
    final contact = Contact(name: req.name, identity: id);
    _qrContacts[id.keyIdHex] = contact;
    try {
      await _keyVault.saveContact(contact);
    } on Object catch (e) {
      debugPrint('CrowdHops: could not save accepted contact ($e)');
    }
    await _registerFriend(id.keyIdHex, req.name, id.signPublicKey);
    declineFriendRequest(contactId);
  }

  @override
  void declineFriendRequest(String contactId) {
    if (!_snapshot.pendingFriendRequests.any((r) => r.contactId == contactId)) {
      return;
    }
    _snapshot = _copySnapshot(
      pendingFriendRequests: _snapshot.pendingFriendRequests
          .where((r) => r.contactId != contactId)
          .toList(),
    );
    notifyListeners();
  }

  Future<void> _registerFriend(
    String keyIdHex,
    String name,
    Uint8List signingPubKey,
  ) async {
    await initialize();
    _friendPubKeys[keyIdHex] = signingPubKey;
    await _store.saveFriendPubKey(keyIdHex, signingPubKey);

    final friendId = 'f-$keyIdHex';
    if (!_snapshot.friends.any((f) => f.id == friendId)) {
      final friend = FriendNode(
        id: friendId,
        name: name,
        ephemeralIdHex: keyIdHex,
        delta: _snapshot.me.delta,
        batteryPct: 80,
        lastSeenAt: DateTime.now(),
        hops: 1,
        rssi: -52,
        isLostPhone: false,
        flashSyncActive: false,
        flashHue: _snapshot.me.flashHue,
        quickStatus: 'QR adăugat · E2EE',
      );
      await _store.upsertFriend(friend);
      final conv = Conversation(
        id: 'dm:$friendId',
        kind: ConversationKind.dm,
        title: name,
        subtitle: 'DM · E2EE',
        avatarText: name.length >= 2
            ? name.substring(0, 2).toUpperCase()
            : name.toUpperCase(),
        unreadCount: 0,
        friendId: friendId,
      );
      await _store.upsertConversation(conv);
      _snapshot = _copySnapshot(
        friends: [..._snapshot.friends, friend],
        conversations: [..._snapshot.conversations, conv],
      );
      notifyListeners();
      // Tell the new friend where we are now (or that we are in Ghost Mode),
      // instead of waiting for the next heartbeat.
      if (_snapshot.me.ghostMode) {
        unawaited(publishGhostLocationWipe());
      } else {
        unawaited(flushLastKnownLocation());
      }
    }
  }

  Future<void> _applyRemoteUnfriend(String senderKeyIdHex) async {
    final friendId = 'f-$senderKeyIdHex';
    final contactId = 'c-$senderKeyIdHex';
    final dmId = 'dm:$friendId';
    final dmContactId = 'dm:$contactId';

    _qrContacts.remove(senderKeyIdHex);
    _qrContacts.remove(friendId);
    _qrContacts.remove(contactId);
    _friendPubKeys.remove(senderKeyIdHex);

    final nextFriends = _snapshot.friends
        .where((f) =>
            f.id != friendId &&
            f.id != contactId &&
            f.ephemeralIdHex != senderKeyIdHex)
        .toList();
    final nextConvs = _snapshot.conversations
        .where((c) => c.id != dmId && c.id != dmContactId)
        .toList();
    final nextMsgs = _snapshot.messages
        .where((m) => m.conversationId != dmId && m.conversationId != dmContactId)
        .toList();
    final nextPending = _snapshot.pendingFriendRequests
        .where((r) => r.contactId != contactId)
        .toList();

    if (!_disposed) {
      _snapshot = _copySnapshot(
        friends: nextFriends,
        conversations: nextConvs,
        messages: nextMsgs,
        pendingFriendRequests: nextPending,
      );
      notifyListeners();
    }

    try {
      await _keyVault.removeContact(contactId);
      await _keyVault.removeContact(friendId);
    } on Object catch (_) {}
    if (_initialized && !_disposed) {
      await _store.deleteFriend(friendId);
      await _store.deleteFriend(contactId);
      await _store.deleteConversation(dmId);
      await _store.deleteConversation(dmContactId);
    }
  }

  Future<void> _broadcastSignedUnfriend({
    Uint8List? targetKeyId,
    SimpleKeyPair? signingKeyPair,
    Uint8List? senderKeyId,
  }) async {
    final kp = signingKeyPair ?? _myKeyPair;
    final sid = senderKeyId ?? _mySenderKeyId;
    if (!_initialized || _disposed || kp == null || sid.length != 4) return;
    final payload = WireCodec.encodeUnfriendPayload(targetKeyId: targetKeyId);
    final unsigned = WireMeshPacket(
      type: PacketType.unfriend,
      priority: QoSPriority.highP1,
      ttl: 6,
      hopCount: 0,
      msgIdBytes: _crypto.randomBytes(8),
      senderKeyId: Uint8List.fromList(sid),
      timestampSec: _unixSec,
      geoHint: _hiddenGeo,
      payload: payload,
    );
    final signed = await _crypto.signPacket(unsigned, kp);
    await _queueAndSendWirePacket(signed);
  }

  @override
  void toggleFindMeFlash([String? targetFriendId]) {
    final nextActive = !_snapshot.me.flashSyncActive;
    _snapshot = _copySnapshot(
      me: _snapshot.me.copyWith(flashSyncActive: nextActive),
      friends: _snapshot.friends
          .map((f) => targetFriendId == null || f.id == targetFriendId
              ? f.copyWith(flashSyncActive: nextActive)
              : f)
          .toList(),
    );
    notifyListeners();
    if (_initialized) {
      unawaited(_publishLocalBeacon());
    }
  }

  @override
  void toggleLostPhone(String friendId) {
    final idx = _snapshot.friends.indexWhere((f) => f.id == friendId);
    if (idx == -1) return;
    final target = _snapshot.friends[idx];
    final nextLost = !target.isLostPhone;

    // Private AirTag BLE status: never broadcast to Squad group chat.
    _snapshot = _copySnapshot(
      friends: _snapshot.friends
          .map((f) => f.id == friendId ? f.copyWith(isLostPhone: nextLost) : f)
          .toList(),
    );
    notifyListeners();
    if (_initialized) {
      unawaited(_store.upsertFriend(_snapshot.friends[idx]));
    }
  }
}
