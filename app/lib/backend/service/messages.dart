part of '../local_mesh_service.dart';

/// Chat: sending encrypted messages, adding a message to the conversation
/// list, unread counts, notifications and the in-app banner.
mixin _Messages on _ServiceState, _Zones, _Identity, _Outbound {
  Future<void> _appendUiMessage(MeshMessage msg, {bool triggerNotify = true}) async {
    if (_disposed) return;
    if (_snapshot.messages.any((m) => m.msgId == msg.msgId)) return;

    await _store.saveMessage(msg);
    if (_disposed) return;

    final fromOther = msg.senderId != _snapshot.me.id;
    AppNotification? notif;
    if (fromOther && triggerNotify && _snapshot.me.notificationsEnabled) {
      notif = AppNotification(
        id: 'notif-${msg.msgId}',
        title: msg.senderName,
        body: msg.text,
        conversationId: msg.conversationId,
        isOfficial: msg.type == PacketType.officialAlert,
        isSos: msg.type == PacketType.sos,
        createdAt: DateTime.now(),
        read: false,
      );
      await _store.saveNotification(notif);
      if (_disposed) return;
      _scheduleBannerDismiss();
      final conv = _snapshot.conversations
          .where((c) => c.id == msg.conversationId)
          .firstOrNull;
      LocalPushBridge.showPush(
        title: notif.title,
        body: notif.body,
        // One notification per conversation: its messages stack in it.
        threadId: msg.conversationId,
        threadTitle: conv?.title,
        isGroup: conv != null && conv.kind != ConversationKind.dm,
      );
    }

    // Re-read the latest _snapshot synchronously AFTER all awaits so
    // concurrent updates (e.g. _recordGroupMember or another incoming message)
    // are never overwritten by a stale pre-await copy.
    if (_snapshot.messages.any((m) => m.msgId == msg.msgId)) return;
    final updated = [..._snapshot.messages, msg]..sort((a, b) {
        if (a.priority != b.priority &&
            (a.priority == QoSPriority.criticalP0 ||
                b.priority == QoSPriority.criticalP0)) {
          return a.priority.index.compareTo(b.priority.index);
        }
        return a.timestamp.compareTo(b.timestamp);
      });

    final updatedConvs = _snapshot.conversations.map((c) {
      if (c.id == msg.conversationId && fromOther) {
        final nextC = c.copyWith(unreadCount: c.unreadCount + 1);
        unawaited(_store.upsertConversation(nextC));
        return nextC;
      }
      return c;
    }).toList();

    final nextBanner = notif ?? _snapshot.activeBanner;
    final nextNotifications = notif != null
        ? [notif, ..._snapshot.notifications]
        : _snapshot.notifications;

    _snapshot = _copySnapshot(
      conversations: updatedConvs,
      messages: updated,
      activeBanner: nextBanner,
      notifications: nextNotifications,
      telemetry: _snapshot.telemetry.copyWith(seenCacheSize: _router.seenCacheSize),
    );
    if (!_disposed) {
      notifyListeners();
    }
  }

  void _scheduleBannerDismiss() {
    _bannerTimer?.cancel();
    if (!_autoTick) return;
    _bannerTimer = Timer(const Duration(milliseconds: 4500), dismissNotificationBanner);
  }

  @override
  void sendMessage(String conversationId, String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    final convIdx =
        _snapshot.conversations.indexWhere((c) => c.id == conversationId);
    if (convIdx != -1 && _snapshot.conversations[convIdx].readOnly) return;

    unawaited(_sendEncryptedChatAsync(conversationId, trimmed, subtype: 0));
  }

  Future<void> _sendEncryptedChatAsync(
    String conversationId,
    String text, {
    required int subtype,
  }) async {
    final msgIdBytes = _crypto.randomBytes(8);
    final msgIdHex = WireCodec.bytesToHex(msgIdBytes);
    final packetType =
        subtype == 1 ? PacketType.squadLocation : PacketType.squadChat;

    await _appendUiMessage(
      MeshMessage(
        msgId: msgIdHex,
        conversationId: conversationId,
        type: packetType,
        priority: QoSPriority.normalP2,
        ttl: 6,
        hopCount: 0,
        senderId: _snapshot.me.id,
        senderName: 'Tu',
        text: text,
        timestamp: DateTime.now(),
        verifiedEd25519: false,
        encryptedE2EE: true,
        hopTrace: [
          subtype == 1 ? 'Tu (Smart Meeting)' : 'Tu (AES-256-GCM)',
          '${_snapshot.telemetry.activeBlePeers} peers',
        ],
      ),
    );

    if (!_initialized) return;

    // 1-to-1 E2EE DirectMessage (X25519 ephemeral + personal static auth) for QR contacts
    // (covers both normal chat subtype=0 and Smart Meeting location subtype=1).
    if ((subtype == 0 || subtype == 1) && conversationId.startsWith('dm:')) {
      final contactId = conversationId.substring(3);
      final keyHex = contactId.startsWith('f-') ? contactId.substring(2) : contactId;
      final contact = _qrContacts[keyHex] ?? _qrContacts[contactId];
      if (contact != null) {
        await _ensureE2eeReady();
        final cipher = _dmCipher;
        final maxTextBytes =
            subtype == 1 ? DmCipher.maxPlaintext - 2 : DmCipher.maxPlaintext;
        final rawText = WireCodec.encodeUtf8Bounded(text, maxTextBytes);
        final plainBytes = subtype == 1
            ? Uint8List.fromList([0, 1, ...rawText])
            : rawText;
        if (cipher != null) {
          final sealed = await cipher.seal(
            recipient: contact.identity,
            plaintext: plainBytes,
            priority: QoSPriority.normalP2,
            ttl: 8,
            geoHint: MeshPacket.unknownGeo,
            msgId: msgIdBytes,
          );
          await _queueAndSendWirePacket(WireMeshPacket.decode(sealed.encode()));
          return;
        }
      }
    }

    final plain = WireCodec.encodeSquadPlaintext(
      conversationId: conversationId,
      subtype: subtype,
      text: text,
      senderName: _snapshot.me.fullName,
    );
    final stub = WireMeshPacket(
      type: packetType,
      priority: QoSPriority.normalP2,
      ttl: 6,
      hopCount: 0,
      msgIdBytes: msgIdBytes,
      senderKeyId: _mySenderKeyId,
      timestampSec: _unixSec,
      // Plaintext header: never put the sender's position here.
      geoHint: _hiddenGeo,
      payload: Uint8List(0),
    );
    final rootKey = _groupSquadKeys[conversationId]?.rootKey ?? _squadRootKey;
    final enc = await _crypto.encryptSquadPayload(
      squadRootKey: rootKey,
      plaintext: plain,
      aad: stub.aeadAad(),
    );
    await _queueAndSendWirePacket(stub.withPayload(enc));
  }

  @override
  void sendQuickStatus(String conversationId, String status) =>
      sendMessage(conversationId, status);

  @override
  void markConversationRead(String conversationId) {
    _snapshot = _copySnapshot(
      conversations: _snapshot.conversations
          .map((c) => c.id == conversationId ? c.copyWith(unreadCount: 0) : c)
          .toList(),
      notifications: _snapshot.notifications
          .map((n) => n.conversationId == conversationId
              ? n.copyWith(read: true)
              : n)
          .toList(),
    );
    notifyListeners();
    if (_initialized) {
      for (final c in _snapshot.conversations) {
        if (c.id == conversationId) {
          unawaited(_store.upsertConversation(c));
        }
      }
      unawaited(_store.markConversationNotificationsRead(conversationId));
    }
  }

  @override
  void toggleNotifications() {
    _snapshot = _copySnapshot(
      me: _snapshot.me.copyWith(
        notificationsEnabled: !_snapshot.me.notificationsEnabled,
      ),
    );
    notifyListeners();
    if (_initialized) unawaited(_persistIdentity());
  }

  @override
  void dismissNotificationBanner() {
    if (_snapshot.activeBanner == null) return;
    _bannerTimer?.cancel();
    _snapshot = _copySnapshot(clearBanner: true);
    notifyListeners();
  }

  @override
  void markAllNotificationsRead() {
    final cleared = _snapshot.conversations
        .map((c) => c.unreadCount == 0 ? c : c.copyWith(unreadCount: 0))
        .toList();
    _snapshot = _copySnapshot(
      conversations: cleared,
      notifications:
          _snapshot.notifications.map((n) => n.copyWith(read: true)).toList(),
    );
    notifyListeners();
    if (_initialized) {
      unawaited(_store.markAllNotificationsRead());
      for (final c in cleared) {
        unawaited(_store.upsertConversation(c));
      }
    }
  }

  @override
  void simulateIncomingMessage() {
    if (_initialized && _transport is LoopbackSimTransport) {
      final sim = _transport as LoopbackSimTransport;
      unawaited(
        sim.emitEncryptedSquadChat(
          peerIndex: 0,
          conversationId: 'dm:f-alex',
          text: 'Suntem pe stânga la Main Stage, hai încoace!',
        ),
      );
      return;
    }
    unawaited(
      _appendUiMessage(
        MeshMessage(
          msgId: 'in-${WireCodec.bytesToHex(_crypto.randomBytes(4))}',
          conversationId: 'dm:f-alex',
          type: PacketType.squadChat,
          priority: QoSPriority.normalP2,
          ttl: 5,
          hopCount: 2,
          senderId: 'f-alex',
          senderName: 'Alex',
          text: 'Suntem pe stânga la Main Stage, hai încoace!',
          timestamp: DateTime.now(),
          verifiedEd25519: false,
          encryptedE2EE: true,
          hopTrace: const ['Alex', 'Tu'],
        ),
      ),
    );
  }

  @override
  void proposeSmartMeeting(String conversationId, MeetingRecommendation rec) {
    final l10n = L10n(_snapshot.me.language);
    final meeting = ActiveMeeting(
      zoneName: rec.zoneName,
      delta: rec.delta,
      proposedBy: _snapshot.me.fullName,
      createdAt: DateTime.now(),
    );
    _snapshot = _copySnapshot(activeMeeting: meeting);
    notifyListeners();
    unawaited(
      _sendEncryptedChatAsync(
        conversationId,
        l10n.meetingProposedMsg(rec.zoneName, rec.avgDistM),
        subtype: 1,
      ),
    );
  }

  @override
  void notifyLostItemFoundByName() {
    final full = _snapshot.me.fullName;
    final text =
        '$full, un obiect pierdut pe numele tău (portofel / act) a fost predat la cortul Lost & Found (lângă Intrare). Te așteptăm cu buletinul!';
    if (_initialized && _transport is LoopbackSimTransport) {
      unawaited(
        (_transport as LoopbackSimTransport).emitOfficialAlertPacket(
          text: text,
          subtype: 1,
        ),
      );
      return;
    }
    injectOfficialAlert(text);
  }

  @override
  void injectOfficialAlert(String text, {bool spoofed = false}) {
    unawaited(_injectOfficialAlertAsync(text, spoofed: spoofed));
  }

  Future<void> _injectOfficialAlertAsync(String text, {bool spoofed = false}) async {
    if (_initialized && _transport is LoopbackSimTransport) {
      await (_transport as LoopbackSimTransport).emitOfficialAlertPacket(
        text: text,
        spoofed: spoofed,
      );
      return;
    }

    if (spoofed) {
      _router.packetsRateLimited++;
      _snapshot = _copySnapshot(
        telemetry: _snapshot.telemetry.copyWith(
          packetsRateLimited: _router.packetsRateLimited,
        ),
      );
      notifyListeners();
      return;
    }

    await _appendUiMessage(
      MeshMessage(
        msgId: 'org-${WireCodec.bytesToHex(_crypto.randomBytes(4))}',
        conversationId: 'channel:official',
        type: PacketType.officialAlert,
        priority: QoSPriority.highP1,
        ttl: 10,
        hopCount: 1,
        senderId: 'org-bp-root',
        senderName: 'Beach, Please! Official & SOS',
        text: text,
        timestamp: DateTime.now(),
        verifiedEd25519: true,
        encryptedE2EE: false,
        hopTrace: const ['Organizer Key (Ed25519)', 'Gateway-Stage', 'Tu'],
      ),
    );
  }
}
