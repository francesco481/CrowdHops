import 'dart:async';
import 'dart:math' as math;
import '../domain/geo.dart';
import '../domain/models.dart';
import 'mesh_service.dart';

class MockMeshService extends MeshService {
  MockMeshService({bool autoTick = true}) {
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
        senderName: 'Beach, Please! Official',
        text:
            'Surprise guest pe Main Stage în 15 min! Folosiți coridoarele laterale pentru acces rapid.',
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
        delta: GeoDelta4(dx: 12, dy: 58),
        headingDeg: 18,
        ghostMode: false,
        autoBatterySaver: true,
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
          delta: const GeoDelta4(dx: 38, dy: 145),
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
          delta: const GeoDelta4(dx: 215, dy: -118),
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
          delta: const GeoDelta4(dx: -12, dy: 16),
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
          delta: GeoDelta4(dx: 0, dy: 210),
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
          delta: GeoDelta4(dx: -240, dy: 80),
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
          delta: GeoDelta4(dx: 120, dy: 65),
          neighborDensity: 175,
          estimatedWaitMin: 26,
          hypeVotes: 11,
          crowdedVotes: 48,
          hasAnchorBeacon: true,
        ),
        FestivalZone(
          id: 4,
          name: 'Bar Plajă Sud #4',
          kind: ZoneKind.bar,
          delta: GeoDelta4(dx: 230, dy: -130),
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
          delta: GeoDelta4(dx: -155, dy: -110),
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
          delta: GeoDelta4(dx: -30, dy: -260),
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
          subtitle: 'Canal oficial · doar citire',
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
          subtitle: 'Privat · E2EE',
          avatarText: 'AL',
          unreadCount: 1,
          friendId: 'f-alex',
        ),
        Conversation(
          id: 'dm:f-mara',
          kind: ConversationKind.dm,
          title: 'Mara',
          subtitle: 'Privat · E2EE',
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

    if (autoTick) {
      _timer = Timer.periodic(
        const Duration(milliseconds: 2500),
        (_) => stepSimulation(),
      );
    }
  }

  final _rng = math.Random();
  final _seenMsgIds = <String>{};
  late MeshSnapshot _snapshot;
  Timer? _timer;
  int _tickCount = 0;

  @override
  MeshSnapshot get snapshot => _snapshot;

  String _randomHex(int bytes) {
    final buf = StringBuffer();
    for (var i = 0; i < bytes; i++) {
      buf.write(_rng.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return buf.toString();
  }

  void _enqueueMessage(MeshMessage msg) {
    if (_seenMsgIds.contains(msg.msgId)) {
      _snapshot = MeshSnapshot(
        me: _snapshot.me,
        friends: _snapshot.friends,
        zones: _snapshot.zones,
        conversations: _snapshot.conversations,
        messages: _snapshot.messages,
        sos: _snapshot.sos,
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

    _snapshot = MeshSnapshot(
      me: _snapshot.me,
      friends: _snapshot.friends,
      zones: _snapshot.zones,
      conversations: updatedConvs,
      messages: updated,
      sos: _snapshot.sos,
      telemetry: _snapshot.telemetry.copyWith(
        seenCacheSize: _seenMsgIds.length,
        packetsForwarded: _snapshot.telemetry.relayRole == RelayRole.relay
            ? _snapshot.telemetry.packetsForwarded + 1
            : _snapshot.telemetry.packetsForwarded,
      ),
    );
    notifyListeners();
  }

  @override
  void sendMessage(String conversationId, String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    final convIdx =
        _snapshot.conversations.indexWhere((c) => c.id == conversationId);
    if (convIdx != -1 && _snapshot.conversations[convIdx].readOnly) return;
    final isChannel =
        convIdx != -1 && _snapshot.conversations[convIdx].kind == ConversationKind.channel;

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
    if (idx == -1 || _snapshot.conversations[idx].unreadCount == 0) return;
    _snapshot = MeshSnapshot(
      me: _snapshot.me,
      friends: _snapshot.friends,
      zones: _snapshot.zones,
      conversations: _snapshot.conversations
          .map((c) => c.id == conversationId ? c.copyWith(unreadCount: 0) : c)
          .toList(),
      messages: _snapshot.messages,
      sos: _snapshot.sos,
      telemetry: _snapshot.telemetry,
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
    _snapshot = MeshSnapshot(
      me: _snapshot.me,
      friends: _snapshot.friends,
      zones: _snapshot.zones,
      conversations: [newConv, ..._snapshot.conversations],
      messages: _snapshot.messages,
      sos: _snapshot.sos,
      telemetry: _snapshot.telemetry,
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

    _snapshot = MeshSnapshot(
      me: _snapshot.me,
      friends: _snapshot.friends,
      zones: _snapshot.zones,
      conversations: _snapshot.conversations,
      messages: _snapshot.messages,
      sos: SosState(
        active: true,
        sentAt: DateTime.now(),
        lastPacketId: sosId,
        nearestSecurityZone: nearest.name,
        nearestSecurityDistM: bestDist,
        hopsToGateway: 2,
      ),
      telemetry: _snapshot.telemetry,
    );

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
            'SOS @ (${dxStr}m, ${dyStr}m) • Bat ${_snapshot.telemetry.batteryPct}% • Grupa ${card.bloodType} • Alergii: ${card.allergies.isEmpty ? 'niciuna' : card.allergies}',
        timestamp: DateTime.now(),
        verifiedEd25519: true,
        encryptedE2EE: false,
        hopTrace: ['Tu (P0 Critical)', 'Relay-a94f', nearest.name],
      ),
    );
  }

  @override
  void cancelSos() {
    _snapshot = MeshSnapshot(
      me: _snapshot.me,
      friends: _snapshot.friends,
      zones: _snapshot.zones,
      conversations: _snapshot.conversations,
      messages: _snapshot.messages,
      sos: const SosState(active: false),
      telemetry: _snapshot.telemetry,
    );
    notifyListeners();
  }

  @override
  void toggleFindMeFlash([String? targetFriendId]) {
    final nextActive = !_snapshot.me.flashSyncActive;
    _snapshot = MeshSnapshot(
      me: _snapshot.me.copyWith(flashSyncActive: nextActive),
      friends: _snapshot.friends
          .map((f) => targetFriendId == null || f.id == targetFriendId
              ? f.copyWith(flashSyncActive: nextActive)
              : f)
          .toList(),
      zones: _snapshot.zones,
      conversations: _snapshot.conversations,
      messages: _snapshot.messages,
      sos: _snapshot.sos,
      telemetry: _snapshot.telemetry,
    );
    notifyListeners();
  }

  @override
  void toggleGhostMode() {
    _snapshot = MeshSnapshot(
      me: _snapshot.me.copyWith(ghostMode: !_snapshot.me.ghostMode),
      friends: _snapshot.friends,
      zones: _snapshot.zones,
      conversations: _snapshot.conversations,
      messages: _snapshot.messages,
      sos: _snapshot.sos,
      telemetry: _snapshot.telemetry,
    );
    notifyListeners();
  }

  @override
  void toggleAutoBatterySaver() {
    _snapshot = MeshSnapshot(
      me: _snapshot.me.copyWith(autoBatterySaver: !_snapshot.me.autoBatterySaver),
      friends: _snapshot.friends,
      zones: _snapshot.zones,
      conversations: _snapshot.conversations,
      messages: _snapshot.messages,
      sos: _snapshot.sos,
      telemetry: _snapshot.telemetry,
    );
    notifyListeners();
  }

  @override
  void updateProfile({required String firstName, required String lastName}) {
    _snapshot = MeshSnapshot(
      me: _snapshot.me.copyWith(
        firstName: firstName.trim().isEmpty ? _snapshot.me.firstName : firstName.trim(),
        lastName: lastName.trim().isEmpty ? _snapshot.me.lastName : lastName.trim(),
      ),
      friends: _snapshot.friends,
      zones: _snapshot.zones,
      conversations: _snapshot.conversations,
      messages: _snapshot.messages,
      sos: _snapshot.sos,
      telemetry: _snapshot.telemetry,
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

    _snapshot = MeshSnapshot(
      me: _snapshot.me,
      friends: _snapshot.friends
          .map((f) => f.id == friendId ? f.copyWith(isLostPhone: nextLost) : f)
          .toList(),
      zones: _snapshot.zones,
      conversations: _snapshot.conversations,
      messages: _snapshot.messages,
      sos: _snapshot.sos,
      telemetry: _snapshot.telemetry,
    );

    if (nextLost) {
      _enqueueMessage(
        MeshMessage(
          msgId: 'lost-${_randomHex(4)}',
          conversationId: 'group:squad-bp42',
          type: PacketType.lostPhone,
          priority: QoSPriority.backgroundP3,
          ttl: 10,
          hopCount: 1,
          senderId: _snapshot.me.id,
          senderName: 'AirTag Mesh',
          text:
              'Telefonul lui ${target.name} marcat PIERDUT. Nodurile BLE din apropiere raportează locația discret către Squad & Lost & Found.',
          timestamp: DateTime.now(),
          verifiedEd25519: true,
          encryptedE2EE: false,
          hopTrace: const ['Tu', 'Cort Lost & Found'],
        ),
      );
    } else {
      notifyListeners();
    }
  }

  @override
  void reportZoneVibe(int zoneId, {required bool isHype}) {
    final idx = _snapshot.zones.indexWhere((z) => z.id == zoneId);
    if (idx == -1) return;
    final zone = _snapshot.zones[idx];
    _snapshot = MeshSnapshot(
      me: _snapshot.me,
      friends: _snapshot.friends,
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
      conversations: _snapshot.conversations,
      messages: _snapshot.messages,
      sos: _snapshot.sos,
      telemetry: _snapshot.telemetry.copyWith(
        packetsForwarded: _snapshot.telemetry.packetsForwarded + 1,
      ),
    );
    notifyListeners();
  }

  @override
  void updateMedicalCard(MedicalCard card) {
    _snapshot = MeshSnapshot(
      me: _snapshot.me.copyWith(medicalCard: card),
      friends: _snapshot.friends,
      zones: _snapshot.zones,
      conversations: _snapshot.conversations,
      messages: _snapshot.messages,
      sos: _snapshot.sos,
      telemetry: _snapshot.telemetry,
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
    _snapshot = MeshSnapshot(
      me: _snapshot.me,
      friends: _snapshot.friends,
      zones: _snapshot.zones,
      conversations: _snapshot.conversations,
      messages: _snapshot.messages,
      sos: _snapshot.sos,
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
    _snapshot = MeshSnapshot(
      me: _snapshot.me,
      friends: _snapshot.friends,
      zones: _snapshot.zones,
      conversations: _snapshot.conversations,
      messages: _snapshot.messages,
      sos: _snapshot.sos,
      telemetry: _snapshot.telemetry.copyWith(
        isCharging: charging,
        relayRole: nextRole,
      ),
    );
    notifyListeners();
  }

  @override
  void setHeadingDeg(double deg) {
    _snapshot = MeshSnapshot(
      me: _snapshot.me.copyWith(headingDeg: ((deg % 360) + 360) % 360),
      friends: _snapshot.friends,
      zones: _snapshot.zones,
      conversations: _snapshot.conversations,
      messages: _snapshot.messages,
      sos: _snapshot.sos,
      telemetry: _snapshot.telemetry,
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

    _snapshot = MeshSnapshot(
      me: _snapshot.me.copyWith(delta: clamped),
      friends: _snapshot.friends,
      zones: _snapshot.zones,
      conversations: _snapshot.conversations,
      messages: _snapshot.messages,
      sos: _snapshot.sos,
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
    _snapshot = MeshSnapshot(
      me: _snapshot.me,
      friends: _snapshot.friends,
      zones: _snapshot.zones,
      conversations: _snapshot.conversations,
      messages: _snapshot.messages,
      sos: _snapshot.sos,
      telemetry: _snapshot.telemetry.copyWith(networkMode: mode),
    );
    notifyListeners();
  }

  @override
  void injectOfficialAlert(String text, {bool spoofed = false}) {
    if (spoofed) {
      _snapshot = MeshSnapshot(
        me: _snapshot.me,
        friends: _snapshot.friends,
        zones: _snapshot.zones,
        conversations: _snapshot.conversations,
        messages: _snapshot.messages,
        sos: _snapshot.sos,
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
        senderName: 'Beach, Please! Official',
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

    _snapshot = MeshSnapshot(
      me: _snapshot.me,
      friends: movedFriends,
      zones: _snapshot.zones,
      conversations: _snapshot.conversations,
      messages: _snapshot.messages,
      sos: _snapshot.sos,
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
    super.dispose();
  }
}
