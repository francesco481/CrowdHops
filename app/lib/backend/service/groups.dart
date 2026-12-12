part of '../local_mesh_service.dart';

/// Groups: creating one, inviting by QR code, joining, leaving, deleting.
mixin _Groups on _ServiceState, _Zones, _Identity, _Outbound {
  /// This service keeps one squad key for all group conversations (the
  /// conversation id travels inside the encrypted payload), so every group's
  /// invite carries that key.
  @override
  Future<String> groupInviteCode(String conversationId) async {
    final conv = _snapshot.conversations
        .where((c) => c.id == conversationId)
        .firstOrNull;
    if (conv == null || conv.kind != ConversationKind.group) {
      throw ArgumentError.value(conversationId, 'conversationId', 'not a group');
    }
    await initialize();
    final squad =
        _groupSquadKeys[conversationId] ?? await SquadKey.fromRootKey(_squadRootKey);
    return GroupInviteCode.encode(
      name: conv.title,
      squad: squad,
      conversationId: conversationId,
      inviterKeyIdHex: _mySenderKeyId.length == 4
          ? WireCodec.bytesToHex(_mySenderKeyId)
          : null,
      adminKeyIdHex: conv.adminKeyIdHex ??
          (_mySenderKeyId.length == 4
              ? WireCodec.bytesToHex(_mySenderKeyId)
              : null),
    );
  }

  /// Joining adopts the invite's squad key in place of the current one, and
  /// files the group under the inviter's conversation id (carried in the
  /// invite), since that id travels inside each encrypted group message.
  @override
  Future<GroupJoinResult> joinGroupFromCode(String code) async {
    final invite = await GroupInviteCode.parse(code);
    await initialize();
    final conversationId = invite.conversationId ??
        _snapshot.conversations
            .where((c) => c.kind == ConversationKind.group)
            .map((c) => c.id)
            .firstOrNull ??
        'group:squad-bp42';
    final alreadyMember =
        constantTimeEquals(invite.squad.rootKey, _squadRootKey) &&
            _snapshot.conversations.any((c) => c.id == conversationId);

    if (!alreadyMember) {
      _squadRootKey = Uint8List.fromList(invite.squad.rootKey);
      _groupSquadKeys[conversationId] = invite.squad;
      await _persistIdentity();
      await _publishLocalBeacon(); // the squad tag depends on the key
      await _ensureGroupConversation(
        conversationId,
        invite.name,
        inviterKeyIdHex: invite.inviterKeyIdHex,
        adminKeyIdHex: invite.adminKeyIdHex,
      );
      notifyListeners();
    }
    return GroupJoinResult(
      conversationId: conversationId,
      name: invite.name,
      alreadyMember: alreadyMember,
    );
  }

  Future<void> _ensureGroupConversation(
    String id,
    String name, {
    String? inviterKeyIdHex,
    String? adminKeyIdHex,
  }) async {
    if (_snapshot.conversations.any((c) => c.id == id)) return;
    final initials = _initials(name);
    final myKeyHex = _mySenderKeyId.length == 4
        ? WireCodec.bytesToHex(_mySenderKeyId)
        : '';
    final initialMembers = <String>{
      _snapshot.me.id,
      if (inviterKeyIdHex != null &&
          inviterKeyIdHex.isNotEmpty &&
          inviterKeyIdHex != myKeyHex)
        'f-$inviterKeyIdHex',
      if (adminKeyIdHex != null &&
          adminKeyIdHex.isNotEmpty &&
          adminKeyIdHex != myKeyHex)
        'f-$adminKeyIdHex',
    }.toList();
    final conv = Conversation(
      id: id,
      kind: ConversationKind.group,
      title: name,
      subtitle: 'Grup privat · E2EE',
      avatarText: initials.isEmpty ? 'GR' : initials,
      unreadCount: 0,
      memberIds: initialMembers,
      adminKeyIdHex: adminKeyIdHex ?? inviterKeyIdHex,
    );
    _snapshot = _copySnapshot(conversations: [conv, ..._snapshot.conversations]);
    await _store.upsertConversation(conv);
  }

  void _recordGroupMember(String conversationId, String memberId) {
    final idx = _snapshot.conversations.indexWhere(
      (c) => c.id == conversationId && c.kind == ConversationKind.group,
    );
    if (idx == -1) return;
    final conv = _snapshot.conversations[idx];
    final next = <String>{
      if (conv.memberIds.isEmpty) _snapshot.me.id,
      ...conv.memberIds,
      memberId,
    }.toList();
    if (next.length == conv.memberIds.length) return;
    final updated = [..._snapshot.conversations];
    updated[idx] = conv.copyWith(memberIds: next);
    _snapshot = _copySnapshot(conversations: updated);
  }

  Future<void> _applyRemoteGroupLeave(
    String conversationId,
    String leaverKeyIdHex,
  ) async {
    final idx = _snapshot.conversations.indexWhere(
      (c) => c.id == conversationId && c.kind == ConversationKind.group,
    );
    if (idx == -1) return;

    final conv = _snapshot.conversations[idx];
    final leaverFriendId = 'f-$leaverKeyIdHex';
    final leaverContactId = 'c-$leaverKeyIdHex';
    final remaining = conv.memberIds
        .where((m) =>
            m != leaverFriendId &&
            m != leaverContactId &&
            m != leaverKeyIdHex)
        .toList();

    // If only 1 person (the local user) remains in the group, auto-delete it.
    if (remaining.length <= 1) {
      await _removeGroupLocally(conversationId);
      return;
    }

    final updated = [..._snapshot.conversations];
    updated[idx] = conv.copyWith(memberIds: remaining);
    if (!_disposed) {
      _snapshot = _copySnapshot(conversations: updated);
      notifyListeners();
    }
    if (_initialized && !_disposed) {
      await _store.upsertConversation(updated[idx]);
    }
  }

  Future<void> _removeGroupLocally(String conversationId) async {
    _groupSquadKeys.remove(conversationId);
    if (!_disposed) {
      _snapshot = _copySnapshot(
        conversations: _snapshot.conversations
            .where((c) => c.id != conversationId)
            .toList(),
        messages: _snapshot.messages
            .where((m) => m.conversationId != conversationId)
            .toList(),
      );
      notifyListeners();
    }
    try {
      await _keyVault.removeSquad(conversationId);
    } on Object catch (_) {}
    if (_initialized && !_disposed) {
      await _store.deleteConversation(conversationId);
    }
  }

  Future<void> _broadcastSignedGroupLeave({
    required String conversationId,
    PacketType packetType = PacketType.groupLeave,
    SimpleKeyPair? signingKeyPair,
    Uint8List? senderPublicKey,
    Uint8List? senderKeyId,
  }) async {
    final kp = signingKeyPair ?? _myKeyPair;
    final pub = senderPublicKey ?? _myPubKey;
    final sid = senderKeyId ?? _mySenderKeyId;
    if (!_initialized ||
        _disposed ||
        kp == null ||
        pub.length != 32 ||
        sid.length != 4) {
      return;
    }
    final payload = packetType == PacketType.groupDelete
        ? WireCodec.encodeGroupDeletePayload(
            adminPublicKey: Uint8List.fromList(pub),
            conversationId: conversationId,
          )
        : WireCodec.encodeGroupLeavePayload(
            senderPublicKey: Uint8List.fromList(pub),
            conversationId: conversationId,
          );
    final unsigned = WireMeshPacket(
      type: packetType,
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
  String createGroup(String title) {
    final clean = title.trim().isEmpty ? 'Grup Nou' : title.trim();
    final id = 'group:${WireCodec.bytesToHex(_crypto.randomBytes(3))}';
    final newConv = Conversation(
      id: id,
      kind: ConversationKind.group,
      title: clean,
      subtitle: 'Grup privat · E2EE',
      avatarText: clean.length >= 2
          ? clean.substring(0, 2).toUpperCase()
          : clean.toUpperCase(),
      unreadCount: 0,
      memberIds: [_snapshot.me.id],
      adminKeyIdHex: _mySenderKeyId.length == 4
          ? WireCodec.bytesToHex(_mySenderKeyId)
          : null,
    );
    _snapshot = _copySnapshot(conversations: [newConv, ..._snapshot.conversations]);
    notifyListeners();
    unawaited(_initGroupKeyAsync(id, clean));
    if (_initialized) {
      unawaited(_store.upsertConversation(newConv));
    }
    return id;
  }

  Future<void> _initGroupKeyAsync(String conversationId, String title) async {
    // The group key comes from the identity, which start-up loads.
    await initialize();
    final epoch = _rekeyEpoch;
    await _ensureE2eeReady();
    if (_disposed ||
        epoch != _rekeyEpoch ||
        !_snapshot.conversations.any((c) => c.id == conversationId)) {
      return;
    }
    if (_mySenderKeyId.length == 4) {
      final adminHex = WireCodec.bytesToHex(_mySenderKeyId);
      final idx =
          _snapshot.conversations.indexWhere((c) => c.id == conversationId);
      if (idx != -1 && _snapshot.conversations[idx].adminKeyIdHex == null) {
        final updated = [..._snapshot.conversations];
        updated[idx] = updated[idx].copyWith(adminKeyIdHex: adminHex);
        _snapshot = _copySnapshot(conversations: updated);
        if (_initialized) {
          unawaited(_store.upsertConversation(updated[idx]));
        }
        notifyListeners();
      }
    }
    final key = await SquadKey.fromRootKey(_squadRootKey);
    if (_disposed ||
        epoch != _rekeyEpoch ||
        !_snapshot.conversations.any((c) => c.id == conversationId)) {
      return;
    }
    _groupSquadKeys[conversationId] = key;
    try {
      await _keyVault.saveSquad(conversationId, key, name: title);
    } on Object catch (_) {}
  }

  @override
  bool isGroupAdmin(String conversationId) {
    final conv = _snapshot.conversations
        .where((c) => c.id == conversationId && c.kind == ConversationKind.group)
        .firstOrNull;
    if (conv == null || _mySenderKeyId.length != 4) return false;
    return conv.adminKeyIdHex == WireCodec.bytesToHex(_mySenderKeyId);
  }

  @override
  void deleteGroup(String conversationId) {
    if (!isGroupAdmin(conversationId)) return;
    final oldKp = _myKeyPair;
    final oldPub = Uint8List.fromList(_myPubKey);
    final oldSenderKeyId = Uint8List.fromList(_mySenderKeyId);

    _groupSquadKeys.remove(conversationId);
    _snapshot = _copySnapshot(
      conversations: _snapshot.conversations
          .where((c) => c.id != conversationId)
          .toList(),
      messages: _snapshot.messages
          .where((m) => m.conversationId != conversationId)
          .toList(),
    );
    notifyListeners();
    unawaited(
      _leaveGroupWithNoticeAsync(
        conversationId: conversationId,
        packetType: PacketType.groupDelete,
        signingKeyPair: oldKp,
        senderPublicKey: oldPub,
        senderKeyId: oldSenderKeyId,
      ),
    );
  }

  @override
  void leaveGroup(String conversationId) {
    final target = _snapshot.conversations
        .where((c) => c.id == conversationId && c.kind == ConversationKind.group)
        .firstOrNull;
    if (target == null) return;

    final oldKp = _myKeyPair;
    final oldPub = Uint8List.fromList(_myPubKey);
    final oldSenderKeyId = Uint8List.fromList(_mySenderKeyId);

    _groupSquadKeys.remove(conversationId);
    _snapshot = _copySnapshot(
      conversations: _snapshot.conversations
          .where((c) => c.id != conversationId)
          .toList(),
      messages: _snapshot.messages
          .where((m) => m.conversationId != conversationId)
          .toList(),
    );
    notifyListeners();
    unawaited(
      _leaveGroupWithNoticeAsync(
        conversationId: conversationId,
        signingKeyPair: oldKp,
        senderPublicKey: oldPub,
        senderKeyId: oldSenderKeyId,
      ),
    );
  }

  Future<void> _leaveGroupWithNoticeAsync({
    required String conversationId,
    PacketType packetType = PacketType.groupLeave,
    required SimpleKeyPair? signingKeyPair,
    required Uint8List senderPublicKey,
    required Uint8List senderKeyId,
  }) async {
    await _broadcastSignedGroupLeave(
      conversationId: conversationId,
      packetType: packetType,
      signingKeyPair: signingKeyPair,
      senderPublicKey: senderPublicKey,
      senderKeyId: senderKeyId,
    );
    try {
      await _keyVault.removeSquad(conversationId);
    } on Object catch (_) {}
    if (_initialized && !_disposed) {
      await _store.deleteConversation(conversationId);
    }
  }
}
