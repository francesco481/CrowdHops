import 'dart:async';
import 'dart:math' as math;
import '../domain/geo.dart';
import '../domain/l10n.dart';
import '../domain/models.dart';
import 'local_push_bridge.dart';
import 'mesh_service.dart';

class MockMeshService extends MeshService {
  MockMeshService({bool autoTick = true}) : _autoTick = autoTick {
    final now = DateTime.now();

    final initialMessages = <MeshMessage>[
      MeshMessage(
        msgId: 'official-01',
        conversationId: 'channel:official',
        type: PacketType.officialAlert,
        priority: QoSPriority.highP1,
        ttl: 8,
        hopCount: 2,
        senderId: 'org-bp-root',
        senderName: 'Beach, Please! Official & SOS',
        text:
            'Alertă meteo: rafale de vânt dinspre mare în următoarele 20 min. Evitați structurile înalte și urmați indicațiile echipelor de siguranță.',
        timestamp: now.subtract(const Duration(minutes: 3)),
        verifiedEd25519: true,
        encryptedE2EE: false,
        hopTrace: const ['Gateway-Main', 'Relay-7f02', 'Tu'],
      ),
      MeshMessage(
        msgId: 'chat-01',
        conversationId: 'group:squad-bp42',
        type: PacketType.squadChat,
        priority: QoSPriority.normalP2,
        ttl: 5,
        hopCount: 2,
        senderId: 'f-alex',
        senderName: 'Alex',
        text: 'Suntem în fața turnului stânga, lângă luminile neon.',
        timestamp: now.subtract(const Duration(seconds: 75)),
        verifiedEd25519: false,
        encryptedE2EE: true,
        hopTrace: const ['Alex', 'Relay-c812', 'Tu'],
      ),
      MeshMessage(
        msgId: 'chat-02',
        conversationId: 'group:squad-bp42',
        type: PacketType.squadChat,
        priority: QoSPriority.normalP2,
        ttl: 5,
        hopCount: 3,
        senderId: 'f-mara',
        senderName: 'Mara',
        text: 'Nu veniți la Bar #1 (coadă ~26m). La Bar #4 merge în 3 minute.',
        timestamp: now.subtract(const Duration(seconds: 35)),
        verifiedEd25519: false,
        encryptedE2EE: true,
        hopTrace: const ['Mara', 'Relay-11aa', 'Relay-7f02', 'Tu'],
      ),
      MeshMessage(
        msgId: 'dm-alex-1',
        conversationId: 'dm:f-alex',
        type: PacketType.squadChat,
        priority: QoSPriority.normalP2,
        ttl: 5,
        hopCount: 1,
        senderId: 'f-alex',
        senderName: 'Alex',
        text: 'Îți țin loc lângă gard, dă-mi ping când vii!',
        timestamp: now.subtract(const Duration(seconds: 48)),
        verifiedEd25519: false,
        encryptedE2EE: true,
        hopTrace: const ['Alex', 'Tu'],
      ),
      MeshMessage(
        msgId: 'dm-mara-1',
        conversationId: 'dm:f-mara',
        type: PacketType.squadChat,
        priority: QoSPriority.normalP2,
        ttl: 5,
        hopCount: 2,
        senderId: 'me-local',
        senderName: 'Tu',
        text: 'Ia-mi și mie o apă dacă e liber la Bar #4 🙏',
        timestamp: now.subtract(const Duration(seconds: 95)),
        verifiedEd25519: false,
        encryptedE2EE: true,
        hopTrace: const ['Tu', 'Mara'],
      ),
    ];

    for (final m in initialMessages) {
      _seenMsgIds.add(m.msgId);
    }

    _snapshot = MeshSnapshot(
      me: const LocalUserState(
        id: 'me-local',
        firstName: 'Andrei',
        lastName: 'Popescu',
        delta: GeoDelta4(dx: -35, dy: -15),
        headingDeg: 18,
        ghostMode: false,
        autoBatterySaver: true,
        notificationsEnabled: true,
        language: AppLanguage.ro,
        flashSyncActive: false,
        flashHue: 155,
        squadCode: 'BP26-NEON-7C4D',
        medicalCard: MedicalCard(
          bloodType: 'A+',
          allergies: 'Penicilină',
          conditions: 'Astm ușor (inhalator în rucsac)',
          emergencyContact: 'Alex (+40 722 000 112)',
        ),
      ),
      friends: [
        FriendNode(
          id: 'f-alex',
          name: 'Alex',
          ephemeralIdHex: 'a94f12c0',
          delta: const GeoDelta4(dx: -115, dy: -65),
          batteryPct: 64,
          lastSeenAt: now.subtract(const Duration(seconds: 4)),
          hops: 2,
          rssi: -71,
          isLostPhone: false,
          flashSyncActive: false,
          flashHue: 155,
          quickStatus: 'Față Main Stage — stânga',
        ),
        FriendNode(
          id: 'f-mara',
          name: 'Mara',
          ephemeralIdHex: '3b81e704',
          delta: const GeoDelta4(dx: 135, dy: 85),
          batteryPct: 48,
          lastSeenAt: now.subtract(const Duration(seconds: 11)),
          hops: 3,
          rssi: -82,
          isLostPhone: false,
          flashSyncActive: false,
          flashHue: 155,
          quickStatus: 'La Bar #4, e liber!',
        ),
        FriendNode(
          id: 'f-vlad',
          name: 'Vlad',
          ephemeralIdHex: '7f02c9d1',
          delta: const GeoDelta4(dx: 20, dy: 15),
          batteryPct: 12,
          lastSeenAt: now.subtract(const Duration(seconds: 28)),
          hops: 1,
          rssi: -63,
          isLostPhone: false,
          flashSyncActive: false,
          flashHue: 155,
          quickStatus: 'Baterie critică (12%)',
          lastBreathNote: 'Lângă turnul de sunet',
        ),
      ],
      zones: const [
        FestivalZone(
          id: 1,
          name: 'Main Stage',
          kind: ZoneKind.stage,
          delta: GeoDelta4(dx: -135, dy: -75),
          neighborDensity: 242,
          estimatedWaitMin: 0,
          hypeVotes: 184,
          crowdedVotes: 61,
          hasAnchorBeacon: true,
        ),
        FestivalZone(
          id: 2,
          name: 'Essence Stage',
          kind: ZoneKind.stage,
          delta: GeoDelta4(dx: -30, dy: 165),
          neighborDensity: 138,
          estimatedWaitMin: 0,
          hypeVotes: 92,
          crowdedVotes: 14,
          hasAnchorBeacon: true,
        ),
        FestivalZone(
          id: 3,
          name: 'Bar Central #1',
          kind: ZoneKind.bar,
          delta: GeoDelta4(dx: 25, dy: 25),
          neighborDensity: 175,
          estimatedWaitMin: 26,
          hypeVotes: 11,
          crowdedVotes: 48,
          hasAnchorBeacon: true,
        ),
        FestivalZone(
          id: 4,
          name: 'Bar Nord #4',
          kind: ZoneKind.bar,
          delta: GeoDelta4(dx: 145, dy: 95),
          neighborDensity: 34,
          estimatedWaitMin: 3,
          hypeVotes: 29,
          crowdedVotes: 4,
          hasAnchorBeacon: true,
        ),
        FestivalZone(
          id: 5,
          name: 'Cort Prim Ajutor',
          kind: ZoneKind.medical,
          delta: GeoDelta4(dx: -175, dy: 55),
          neighborDensity: 19,
          estimatedWaitMin: 2,
          hypeVotes: 0,
          crowdedVotes: 0,
          hasAnchorBeacon: true,
        ),
        FestivalZone(
          id: 6,
          name: 'Intrare / Lost & Found',
          kind: ZoneKind.lostFound,
          delta: GeoDelta4(dx: 220, dy: -35),
          neighborDensity: 68,
          estimatedWaitMin: 5,
          hypeVotes: 4,
          crowdedVotes: 9,
          hasAnchorBeacon: true,
        ),
      ],
      conversations: const [
        Conversation(
          id: 'channel:official',
          kind: ConversationKind.channel,
          title: 'Beach, Please! Official & SOS',
          subtitle: 'Urgențe SOS & obiecte găsite · doar citire',
          avatarText: 'BP',
          verified: true,
          readOnly: true,
          unreadCount: 1,
        ),
        Conversation(
          id: 'group:squad-bp42',
          kind: ConversationKind.group,
          title: 'Squad #BP42',
          subtitle: 'Grup privat · Tu, Alex, Mara, Vlad',
          avatarText: 'SQ',
          unreadCount: 2,
        ),
        Conversation(
          id: 'dm:f-alex',
          kind: ConversationKind.dm,
          title: 'Alex',
          subtitle: 'DM · E2EE',
          avatarText: 'AL',
          unreadCount: 1,
          friendId: 'f-alex',
        ),
        Conversation(
          id: 'dm:f-mara',
          kind: ConversationKind.dm,
          title: 'Mara',
          subtitle: 'DM · E2EE',
          avatarText: 'MA',
          unreadCount: 0,
          friendId: 'f-mara',
        ),
        Conversation(
          id: 'dm:f-vlad',
          kind: ConversationKind.dm,
          title: 'Vlad',
          subtitle: 'Baterie scăzută (12%)',
          avatarText: 'VL',
          unreadCount: 0,
          friendId: 'f-vlad',
        ),
      ],
      messages: initialMessages,
      notifications: [
        AppNotification(
          id: 'notif-init-1',
          title: 'Beach, Please! Official & SOS',
          body: 'Alertă meteo: rafale de vânt dinspre mare în 20 min.',
          conversationId: 'channel:official',
          isOfficial: true,
          isSos: false,
          createdAt: now.subtract(const Duration(minutes: 3)),
          read: false,
        ),
        AppNotification(
          id: 'notif-init-2',
          title: 'Alex',
          body: 'Îți țin loc lângă gard, dă-mi ping când vii!',
          conversationId: 'dm:f-alex',
          isOfficial: false,
          isSos: false,
          createdAt: now.subtract(const Duration(seconds: 48)),
          read: false,
        ),
      ],
      sos: const SosState(active: false),
      telemetry: MeshTelemetry(
        batteryPct: 68,
        isCharging: false,
        relayRole: RelayRole.relay,
        networkMode: NetworkMode.meshOffline,
        activeBlePeers: 19,
        seenCacheSize: _seenMsgIds.length,
        packetsForwarded: 42,
        packetsDeduped: 128,
        packetsRateLimited: 3,
        ephemeralIdHex: '5e29a1b8',
        gnssSyncAccuracyMs: 24,
        anchorCorrected: true,
        nearestAnchorName: 'Main Stage Beacon',
      ),
    );

    if (_autoTick) {
      _timer = Timer.periodic(
        const Duration(milliseconds: 2500),
        (_) => stepSimulation(),
      );
    }
  }

  final bool _autoTick;
  final _rng = math.Random();
  final _seenMsgIds = <String>{};
  late MeshSnapshot _snapshot;
  Timer? _timer;
  Timer? _bannerTimer;
  int _tickCount = 0;

  @override
  MeshSnapshot get snapshot => _snapshot;

  MeshSnapshot _copySnapshot({
    LocalUserState? me,
    List<FriendNode>? friends,
    List<FestivalZone>? zones,
    List<Conversation>? conversations,
    List<MeshMessage>? messages,
    AppNotification? activeBanner,
    bool clearBanner = false,
    List<AppNotification>? notifications,
    ActiveMeeting? activeMeeting,
    bool clearMeeting = false,
    SosState? sos,
    MeshTelemetry? telemetry,
  }) {
    return MeshSnapshot(
      me: me ?? _snapshot.me,
      friends: friends ?? _snapshot.friends,
      zones: zones ?? _snapshot.zones,
      conversations: conversations ?? _snapshot.conversations,
      messages: messages ?? _snapshot.messages,
      activeBanner:
          clearBanner ? null : (activeBanner ?? _snapshot.activeBanner),
      notifications: notifications ?? _snapshot.notifications,
      activeMeeting:
          clearMeeting ? null : (activeMeeting ?? _snapshot.activeMeeting),
      sos: sos ?? _snapshot.sos,
      telemetry: telemetry ?? _snapshot.telemetry,
    );
  }

  String _randomHex(int bytes) {
    final buf = StringBuffer();
    for (var i = 0; i < bytes; i++) {
      buf.write(_rng.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return buf.toString();
  }

  void _enqueueMessage(MeshMessage msg, {bool triggerNotify = true}) {
    if (_seenMsgIds.contains(msg.msgId)) {
      _snapshot = _copySnapshot(
        telemetry: _snapshot.telemetry.copyWith(
          packetsDeduped: _snapshot.telemetry.packetsDeduped + 1,
        ),
      );
      notifyListeners();
      return;
    }

    _seenMsgIds.add(msg.msgId);
    final updated = [..._snapshot.messages, msg]..sort((a, b) {
        if (a.priority != b.priority &&
            (a.priority == QoSPriority.criticalP0 ||
                b.priority == QoSPriority.criticalP0)) {
          return a.priority.index.compareTo(b.priority.index);
        }
        return a.timestamp.compareTo(b.timestamp);
      });

    final fromOther = msg.senderId != _snapshot.me.id;
    final updatedConvs = _snapshot.conversations
        .map((c) => c.id == msg.conversationId && fromOther
            ? c.copyWith(unreadCount: c.unreadCount + 1)
            : c)
        .toList();

    AppNotification? nextBanner = _snapshot.activeBanner;
    var nextNotifications = _snapshot.notifications;

    if (fromOther && triggerNotify && _snapshot.me.notificationsEnabled) {
      final notif = AppNotification(
        id: 'notif-${_randomHex(4)}',
        title: msg.senderName,
        body: msg.text,
        conversationId: msg.conversationId,
        isOfficial: msg.type == PacketType.officialAlert,
        isSos: msg.type == PacketType.sos,
        createdAt: DateTime.now(),
        read: false,
      );
      nextBanner = notif;
      nextNotifications = [notif, ..._snapshot.notifications];
      _scheduleBannerDismiss();

      LocalPushBridge.showPush(
        title: notif.title,
        body: notif.body,
      );
    }

    _snapshot = _copySnapshot(
      conversations: updatedConvs,
      messages: updated,
      activeBanner: nextBanner,
      notifications: nextNotifications,
      telemetry: _snapshot.telemetry.copyWith(
        seenCacheSize: _seenMsgIds.length,
        packetsForwarded: _snapshot.telemetry.relayRole == RelayRole.relay
            ? _snapshot.telemetry.packetsForwarded + 1
            : _snapshot.telemetry.packetsForwarded,
      ),
    );
    notifyListeners();
  }

  void _scheduleBannerDismiss() {
    _bannerTimer?.cancel();
    if (!_autoTick) return;
    _bannerTimer = Timer(const Duration(milliseconds: 4500), () {
      dismissNotificationBanner();
    });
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
    _snapshot = _copySnapshot(
      notifications:
          _snapshot.notifications.map((n) => n.copyWith(read: true)).toList(),
    );
    notifyListeners();
  }

  @override
  void toggleNotifications() {
    _snapshot = _copySnapshot(
      me: _snapshot.me.copyWith(
        notificationsEnabled: !_snapshot.me.notificationsEnabled,
      ),
    );
    notifyListeners();
  }

  @override
  void setLanguage(AppLanguage language) {
    if (_snapshot.me.language == language) return;
    _snapshot = _copySnapshot(
      me: _snapshot.me.copyWith(language: language),
    );
    notifyListeners();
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
    _enqueueMessage(
      MeshMessage(
        msgId: 'meet-${_randomHex(4)}',
        conversationId: conversationId,
        type: PacketType.squadLocation,
        priority: QoSPriority.normalP2,
        ttl: 6,
        hopCount: 0,
        senderId: _snapshot.me.id,
        senderName: 'Tu',
        text: l10n.meetingProposedMsg(rec.zoneName, rec.avgDistM),
        timestamp: DateTime.now(),
        verifiedEd25519: false,
        encryptedE2EE: true,
        hopTrace: ['Tu (Smart Meeting)', 'Squad'],
      ),
    );
  }

  @override
  void clearActiveMeeting() {
    _snapshot = _copySnapshot(clearMeeting: true);
    notifyListeners();
  }

  @override
  void simulateIncomingMessage() {
    final prompts = [
      ('f-alex', 'Alex', 'dm:f-alex', 'Suntem pe stânga la Main Stage, hai încoace!'),
      ('f-mara', 'Mara', 'dm:f-mara', 'Am luat apă, unde ne întâlnim?'),
      ('f-alex', 'Alex', 'group:squad-bp42', 'A început setul pe Main Stage 🔥'),
    ];
    final pick = prompts[_tickCount % prompts.length];
    _tickCount += 1;

    _enqueueMessage(
      MeshMessage(
        msgId: 'in-${_randomHex(4)}',
        conversationId: pick.$3,
        type: PacketType.squadChat,
        priority: QoSPriority.normalP2,
        ttl: 5,
        hopCount: 2,
        senderId: pick.$1,
        senderName: pick.$2,
        text: pick.$4,
        timestamp: DateTime.now(),
        verifiedEd25519: false,
        encryptedE2EE: true,
        hopTrace: [pick.$2, 'Tu'],
      ),
    );
  }

  @override
  void sendMessage(String conversationId, String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    final convIdx =
        _snapshot.conversations.indexWhere((c) => c.id == conversationId);
    if (convIdx != -1 && _snapshot.conversations[convIdx].readOnly) return;
    final isChannel = convIdx != -1 &&
        _snapshot.conversations[convIdx].kind == ConversationKind.channel;

    _enqueueMessage(
      MeshMessage(
        msgId: 'msg-${_randomHex(4)}',
        conversationId: conversationId,
        type: isChannel ? PacketType.zonePulse : PacketType.squadChat,
        priority: isChannel ? QoSPriority.backgroundP3 : QoSPriority.normalP2,
        ttl: isChannel ? 4 : 6,
        hopCount: 0,
        senderId: _snapshot.me.id,
        senderName: 'Tu',
        text: trimmed,
        timestamp: DateTime.now(),
        verifiedEd25519: false,
        encryptedE2EE: !isChannel,
        hopTrace: [
          isChannel ? 'Tu (Public)' : 'Tu (AES-GCM)',
          '${_snapshot.telemetry.activeBlePeers} peers BLE',
        ],
      ),
    );
  }

  @override
  void sendSquadMessage(String text) {
    sendMessage('group:squad-bp42', text);
  }

  @override
  void sendQuickStatus(String conversationId, String status) {
    sendMessage(conversationId, status);
  }

  @override
  void markConversationRead(String conversationId) {
    final idx =
        _snapshot.conversations.indexWhere((c) => c.id == conversationId);
    if (idx == -1) return;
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
  }

  @override
  String createGroup(String title) {
    final clean = title.trim().isEmpty ? 'Grup Nou' : title.trim();
    final id = 'group:${_randomHex(3)}';
    final newConv = Conversation(
      id: id,
      kind: ConversationKind.group,
      title: clean,
      subtitle: 'Grup privat · E2EE',
      avatarText: clean.length >= 2
          ? clean.substring(0, 2).toUpperCase()
          : clean.toUpperCase(),
      unreadCount: 0,
    );
    _snapshot = _copySnapshot(
      conversations: [newConv, ..._snapshot.conversations],
    );
    notifyListeners();
    return id;
  }

  @override
  void triggerSos() {
    final medZones = _snapshot.zones
        .where((z) => z.kind == ZoneKind.medical || z.kind == ZoneKind.lostFound)
        .toList();
    var nearest = medZones.first;
    var bestDist = 1 << 30;
    for (final z in medZones) {
      final d = distanceMeters(_snapshot.me.delta, z.delta);
      if (d < bestDist) {
        bestDist = d;
        nearest = z;
      }
    }

    final delta = _snapshot.me.delta;
    final card = _snapshot.me.medicalCard;
    final sosId = 'sos-${_randomHex(4)}';
    final dxStr = delta.dx >= 0 ? '+${delta.dx}' : '${delta.dx}';
    final dyStr = delta.dy >= 0 ? '+${delta.dy}' : '${delta.dy}';

    final sosNotif = AppNotification(
      id: 'notif-$sosId',
      title: 'SOS trimis către ${nearest.name}',
      body: 'Echipajul de prim ajutor (${bestDist}m) și prietenii tăi au primit poziția.',
      conversationId: 'group:squad-bp42',
      isOfficial: false,
      isSos: true,
      createdAt: DateTime.now(),
      read: false,
    );

    _snapshot = _copySnapshot(
      activeBanner: _snapshot.me.notificationsEnabled ? sosNotif : null,
      notifications: [sosNotif, ..._snapshot.notifications],
      sos: SosState(
        active: true,
        sentAt: DateTime.now(),
        lastPacketId: sosId,
        nearestSecurityZone: nearest.name,
        nearestSecurityDistM: bestDist,
        hopsToGateway: 2,
      ),
    );
    if (_snapshot.me.notificationsEnabled) {
      _scheduleBannerDismiss();
      LocalPushBridge.showPush(title: sosNotif.title, body: sosNotif.body);
    }

    _enqueueMessage(
      MeshMessage(
        msgId: sosId,
        conversationId: 'group:squad-bp42',
        type: PacketType.sos,
        priority: QoSPriority.criticalP0,
        ttl: 12,
        hopCount: 0,
        senderId: _snapshot.me.id,
        senderName: 'SOS URGENT (Tu)',
        text:
            'SOS @ (${dxStr}m, ${dyStr}m) • Grupa ${card.bloodType} • Alergii: ${card.allergies.isEmpty ? 'niciuna' : card.allergies}',
        timestamp: DateTime.now(),
        verifiedEd25519: true,
        encryptedE2EE: false,
        hopTrace: ['Tu (P0 Critical)', 'Relay-a94f', nearest.name],
      ),
    );
  }

  @override
  void cancelSos() {
    _snapshot = _copySnapshot(sos: const SosState(active: false));
    notifyListeners();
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
  }

  @override
  void toggleGhostMode() {
    _snapshot = _copySnapshot(
      me: _snapshot.me.copyWith(ghostMode: !_snapshot.me.ghostMode),
    );
    notifyListeners();
  }

  @override
  void toggleAutoBatterySaver() {
    _snapshot = _copySnapshot(
      me: _snapshot.me.copyWith(autoBatterySaver: !_snapshot.me.autoBatterySaver),
    );
    notifyListeners();
  }

  @override
  void updateProfile({required String firstName, required String lastName}) {
    final cleanFirst =
        firstName.trim().isEmpty ? _snapshot.me.firstName : firstName.trim();
    final cleanLast =
        lastName.trim().isEmpty ? _snapshot.me.lastName : lastName.trim();
    if (cleanFirst == _snapshot.me.firstName &&
        cleanLast == _snapshot.me.lastName) {
      return;
    }

    final officialOnly = _snapshot.conversations
        .where((c) => c.id == 'channel:official')
        .toList();
    _seenMsgIds.clear();
    _snapshot = _copySnapshot(
      me: LocalUserState(
        id: 'me-${_randomHex(4)}',
        firstName: cleanFirst,
        lastName: cleanLast,
        delta: _snapshot.me.delta,
        headingDeg: _snapshot.me.headingDeg,
        ghostMode: _snapshot.me.ghostMode,
        autoBatterySaver: _snapshot.me.autoBatterySaver,
        notificationsEnabled: _snapshot.me.notificationsEnabled,
        language: _snapshot.me.language,
        flashSyncActive: _snapshot.me.flashSyncActive,
        flashHue: _snapshot.me.flashHue,
        squadCode: 'BP26-NEON-${_randomHex(2).toUpperCase()}',
        medicalCard: _snapshot.me.medicalCard,
      ),
      friends: const [],
      conversations: officialOnly,
      messages: const [],
      notifications: const [],
      clearBanner: true,
      clearMeeting: true,
      sos: const SosState(active: false),
      telemetry: _snapshot.telemetry.copyWith(
        ephemeralIdHex: _randomHex(4),
        seenCacheSize: 0,
      ),
    );
    notifyListeners();
  }

  @override
  void notifyLostItemFoundByName() {
    final full = _snapshot.me.fullName;
    _enqueueMessage(
      MeshMessage(
        msgId: 'lf-found-${_randomHex(4)}',
        conversationId: 'channel:official',
        type: PacketType.officialAlert,
        priority: QoSPriority.highP1,
        ttl: 10,
        hopCount: 2,
        senderId: 'org-bp-root',
        senderName: 'Beach, Please! Official & SOS',
        text:
            '$full, un obiect pierdut pe numele tău (portofel / act) a fost predat la cortul Lost & Found (lângă Intrare). Te așteptăm cu buletinul!',
        timestamp: DateTime.now(),
        verifiedEd25519: true,
        encryptedE2EE: false,
        hopTrace: const ['Lost & Found BP', 'Relay', 'Tu'],
      ),
    );
  }

  @override
  void toggleLostPhone(String friendId) {
    final idx = _snapshot.friends.indexWhere((f) => f.id == friendId);
    if (idx == -1) return;
    final target = _snapshot.friends[idx];
    final nextLost = !target.isLostPhone;

    // Keep Lost/Found status private (AirTag BLE beacon only, never broadcast to Squad group chat).
    _snapshot = _copySnapshot(
      friends: _snapshot.friends
          .map((f) => f.id == friendId ? f.copyWith(isLostPhone: nextLost) : f)
          .toList(),
    );
    notifyListeners();
  }

  @override
  void reportZoneVibe(int zoneId, {required bool isHype}) {
    final idx = _snapshot.zones.indexWhere((z) => z.id == zoneId);
    if (idx == -1) return;
    _snapshot = _copySnapshot(
      zones: _snapshot.zones
          .map(
            (z) => z.id == zoneId
                ? z.copyWith(
                    hypeVotes: isHype ? z.hypeVotes + 1 : z.hypeVotes,
                    crowdedVotes: isHype ? z.crowdedVotes : z.crowdedVotes + 1,
                    estimatedWaitMin:
                        isHype ? z.estimatedWaitMin : z.estimatedWaitMin + 2,
                  )
                : z,
          )
          .toList(),
      telemetry: _snapshot.telemetry.copyWith(
        packetsForwarded: _snapshot.telemetry.packetsForwarded + 1,
      ),
    );
    notifyListeners();
  }

  @override
  void updateMedicalCard(MedicalCard card) {
    _snapshot = _copySnapshot(
      me: _snapshot.me.copyWith(medicalCard: card),
    );
    notifyListeners();
  }

  @override
  void setBatteryPct(int pct) {
    final clamped = pct.clamp(1, 100);
    final nextRole = computeRelayRole(
      clamped,
      _snapshot.telemetry.isCharging,
      _snapshot.telemetry.relayRole,
    );
    _snapshot = _copySnapshot(
      telemetry: _snapshot.telemetry.copyWith(
        batteryPct: clamped,
        relayRole: nextRole,
      ),
    );
    notifyListeners();
  }

  @override
  void setCharging(bool charging) {
    final nextRole = computeRelayRole(
      _snapshot.telemetry.batteryPct,
      charging,
      _snapshot.telemetry.relayRole,
    );
    _snapshot = _copySnapshot(
      telemetry: _snapshot.telemetry.copyWith(
        isCharging: charging,
        relayRole: nextRole,
      ),
    );
    notifyListeners();
  }

  @override
  void setHeadingDeg(double deg) {
    _snapshot = _copySnapshot(
      me: _snapshot.me.copyWith(headingDeg: ((deg % 360) + 360) % 360),
    );
    notifyListeners();
  }

  @override
  void setMyDelta(GeoDelta4 delta) {
    final clamped = clampGeoDelta4(delta.dx, delta.dy);
    String? nearestAnchorName;
    var bestAnchorDist = 45;
    for (final z in _snapshot.zones) {
      if (!z.hasAnchorBeacon) continue;
      final d = distanceMeters(clamped, z.delta);
      if (d < bestAnchorDist) {
        bestAnchorDist = d;
        nearestAnchorName = '${z.name} Beacon';
      }
    }

    _snapshot = _copySnapshot(
      me: _snapshot.me.copyWith(delta: clamped),
      telemetry: _snapshot.telemetry.copyWith(
        anchorCorrected: nearestAnchorName != null,
        nearestAnchorName: nearestAnchorName,
        clearAnchorName: nearestAnchorName == null,
      ),
    );
    notifyListeners();
  }

  @override
  void setNetworkMode(NetworkMode mode) {
    _snapshot = _copySnapshot(
      telemetry: _snapshot.telemetry.copyWith(networkMode: mode),
    );
    notifyListeners();
  }

  @override
  void injectOfficialAlert(String text, {bool spoofed = false}) {
    if (spoofed) {
      _snapshot = _copySnapshot(
        telemetry: _snapshot.telemetry.copyWith(
          packetsRateLimited: _snapshot.telemetry.packetsRateLimited + 1,
        ),
      );
      notifyListeners();
      return;
    }

    _enqueueMessage(
      MeshMessage(
        msgId: 'org-${_randomHex(4)}',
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

  @override
  void stepSimulation() {
    _tickCount += 1;
    final now = DateTime.now();
    final movedFriends = <FriendNode>[];
    for (var i = 0; i < _snapshot.friends.length; i++) {
      final f = _snapshot.friends[i];
      if (f.isLostPhone || f.batteryPct <= 10) {
        movedFriends.add(f);
        continue;
      }
      final angle = _tickCount * 0.4 + i * 2.1;
      final stepX = (math.cos(angle) * 3).round();
      final stepY = (math.sin(angle) * 3).round();
      movedFriends.add(
        f.copyWith(
          delta: clampGeoDelta4(f.delta.dx + stepX, f.delta.dy + stepY),
          lastSeenAt: i == 2
              ? f.lastSeenAt
              : now.subtract(Duration(seconds: (i + 1) * 2)),
        ),
      );
    }

    final rotateEphemeral = _tickCount % 12 == 0
        ? _randomHex(4)
        : _snapshot.telemetry.ephemeralIdHex;

    _snapshot = _copySnapshot(
      friends: movedFriends,
      telemetry: _snapshot.telemetry.copyWith(
        ephemeralIdHex: rotateEphemeral,
        packetsDeduped: _snapshot.telemetry.packetsDeduped + 1,
        activeBlePeers: math.max(
          8,
          math.min(
            34,
            _snapshot.telemetry.activeBlePeers + (_tickCount % 3 == 0 ? 1 : -1),
          ),
        ),
      ),
    );
    notifyListeners();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _bannerTimer?.cancel();
    super.dispose();
  }
}
