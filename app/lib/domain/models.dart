enum QoSPriority { criticalP0, highP1, normalP2, backgroundP3 }

enum PacketType {
  sos,
  officialAlert,
  squadChat,
  squadLocation,
  zonePulse,
  lostPhone,
  directMessage,
  friendHandshake,
  unfriend,
  groupLeave,
  groupDelete,
}

enum RelayRole { relay, leaf, lastBreath }

enum NetworkMode { meshOffline, onlineFailover }

enum ZoneKind { stage, bar, medical, gate, lostFound }

enum ConversationKind { dm, group, channel }

enum AppLanguage { ro, en }

class Conversation {
  final String id;
  final ConversationKind kind;
  final String title;
  final String subtitle;
  final String avatarText;
  final bool verified;
  final bool readOnly;
  final int unreadCount;
  final String? friendId;
  final List<String> memberIds;
  final String? adminKeyIdHex;

  const Conversation({
    required this.id,
    required this.kind,
    required this.title,
    required this.subtitle,
    required this.avatarText,
    this.verified = false,
    this.readOnly = false,
    required this.unreadCount,
    this.friendId,
    this.memberIds = const [],
    this.adminKeyIdHex,
  });

  Conversation copyWith({
    int? unreadCount,
    String? subtitle,
    List<String>? memberIds,
    String? adminKeyIdHex,
  }) {
    return Conversation(
      id: id,
      kind: kind,
      title: title,
      subtitle: subtitle ?? this.subtitle,
      avatarText: avatarText,
      verified: verified,
      readOnly: readOnly,
      unreadCount: unreadCount ?? this.unreadCount,
      friendId: friendId,
      memberIds: memberIds ?? this.memberIds,
      adminKeyIdHex: adminKeyIdHex ?? this.adminKeyIdHex,
    );
  }
}

/// 4-byte festival-relative coordinates in meters from Beach, Please! anchor.
class GeoDelta4 {
  final int dx;
  final int dy;

  const GeoDelta4({required this.dx, required this.dy});
}

class FriendNode {
  final String id;
  final String name;
  final String ephemeralIdHex;
  final GeoDelta4 delta;
  final int batteryPct;
  final DateTime lastSeenAt;
  final DateTime? positionUpdatedAt;
  final int hops;
  final int rssi;
  final bool isLostPhone;
  final bool flashSyncActive;
  final int flashHue;
  final String quickStatus;
  final String? lastBreathNote;

  const FriendNode({
    required this.id,
    required this.name,
    required this.ephemeralIdHex,
    required this.delta,
    required this.batteryPct,
    required this.lastSeenAt,
    this.positionUpdatedAt,
    required this.hops,
    required this.rssi,
    required this.isLostPhone,
    required this.flashSyncActive,
    required this.flashHue,
    required this.quickStatus,
    this.lastBreathNote,
  });

  FriendNode copyWith({
    GeoDelta4? delta,
    int? batteryPct,
    DateTime? lastSeenAt,
    DateTime? positionUpdatedAt,
    int? hops,
    int? rssi,
    bool? isLostPhone,
    bool? flashSyncActive,
    String? quickStatus,
  }) {
    return FriendNode(
      id: id,
      name: name,
      ephemeralIdHex: ephemeralIdHex,
      delta: delta ?? this.delta,
      batteryPct: batteryPct ?? this.batteryPct,
      lastSeenAt: lastSeenAt ?? this.lastSeenAt,
      positionUpdatedAt: positionUpdatedAt ?? this.positionUpdatedAt,
      hops: hops ?? this.hops,
      rssi: rssi ?? this.rssi,
      isLostPhone: isLostPhone ?? this.isLostPhone,
      flashSyncActive: flashSyncActive ?? this.flashSyncActive,
      flashHue: flashHue,
      quickStatus: quickStatus ?? this.quickStatus,
      lastBreathNote: lastBreathNote,
    );
  }
}

class FestivalZone {
  final int id;
  final String name;
  final ZoneKind kind;
  final GeoDelta4 delta;
  final int neighborDensity;
  final int estimatedWaitMin;
  final int hypeVotes;
  final int crowdedVotes;
  final bool hasAnchorBeacon;

  const FestivalZone({
    required this.id,
    required this.name,
    required this.kind,
    required this.delta,
    required this.neighborDensity,
    required this.estimatedWaitMin,
    required this.hypeVotes,
    required this.crowdedVotes,
    required this.hasAnchorBeacon,
  });

  FestivalZone copyWith({
    int? id,
    GeoDelta4? delta,
    int? neighborDensity,
    int? estimatedWaitMin,
    int? hypeVotes,
    int? crowdedVotes,
  }) {
    return FestivalZone(
      id: id ?? this.id,
      name: name,
      kind: kind,
      delta: delta ?? this.delta,
      neighborDensity: neighborDensity ?? this.neighborDensity,
      estimatedWaitMin: estimatedWaitMin ?? this.estimatedWaitMin,
      hypeVotes: hypeVotes ?? this.hypeVotes,
      crowdedVotes: crowdedVotes ?? this.crowdedVotes,
      hasAnchorBeacon: hasAnchorBeacon,
    );
  }
}

/// Outcome of scanning a friend's QR code.
class FriendAddResult {
  final String friendId;
  final String name;

  /// True if this exact key was already a contact (nothing new was added).
  final bool alreadyKnown;

  /// 8 digits both phones show; equal codes mean no key was swapped.
  final String safetyCode;

  const FriendAddResult({
    required this.friendId,
    required this.name,
    required this.alreadyKnown,
    required this.safetyCode,
  });
}

/// Outcome of scanning a group invite QR code.
class GroupJoinResult {
  final String conversationId;
  final String name;

  /// True if this phone already had the group's key.
  final bool alreadyMember;

  const GroupJoinResult({
    required this.conversationId,
    required this.name,
    required this.alreadyMember,
  });
}

enum HopRole { sender, relay, recipient }

/// What one node on the path saw of a message: the bytes on air, and whether
/// it could decrypt them. Filled by the crypto simulation, shown in chat.
class HopObservation {
  final String node;
  final HopRole role;
  final bool canRead;
  final int ttl;
  final int hopCount;

  /// Short hex preview of the encrypted payload as this node received it.
  final String wirePreview;
  final int bytesOnAir;

  const HopObservation({
    required this.node,
    required this.role,
    required this.canRead,
    required this.ttl,
    required this.hopCount,
    required this.wirePreview,
    required this.bytesOnAir,
  });
}

class MeshMessage {
  final String msgId;
  final String conversationId;
  final PacketType type;
  final QoSPriority priority;
  final int ttl;
  final int hopCount;
  final String senderId;
  final String senderName;
  final String text;
  final DateTime timestamp;
  final bool verifiedEd25519;
  final bool encryptedE2EE;
  final List<String> hopTrace;
  final List<HopObservation> wireTrace;

  const MeshMessage({
    required this.msgId,
    required this.conversationId,
    required this.type,
    required this.priority,
    required this.ttl,
    required this.hopCount,
    required this.senderId,
    required this.senderName,
    required this.text,
    required this.timestamp,
    required this.verifiedEd25519,
    required this.encryptedE2EE,
    required this.hopTrace,
    this.wireTrace = const [],
  });
}

class MedicalCard {
  final String bloodType;
  final String allergies;
  final String conditions;
  final String emergencyContact;

  const MedicalCard({
    required this.bloodType,
    required this.allergies,
    required this.conditions,
    required this.emergencyContact,
  });
}

class SosState {
  final bool active;
  final DateTime? sentAt;
  final String? lastPacketId;
  final String? nearestSecurityZone;
  final int? nearestSecurityDistM;
  final int? hopsToGateway;

  const SosState({
    required this.active,
    this.sentAt,
    this.lastPacketId,
    this.nearestSecurityZone,
    this.nearestSecurityDistM,
    this.hopsToGateway,
  });
}

class MeshTelemetry {
  final int batteryPct;
  final bool isCharging;
  final RelayRole relayRole;
  final NetworkMode networkMode;
  final int activeBlePeers;
  final int seenCacheSize;
  final int packetsForwarded;
  final int packetsDeduped;
  final int packetsRateLimited;
  final String ephemeralIdHex;
  final int gnssSyncAccuracyMs;
  final bool anchorCorrected;
  final String? nearestAnchorName;

  const MeshTelemetry({
    required this.batteryPct,
    required this.isCharging,
    required this.relayRole,
    required this.networkMode,
    required this.activeBlePeers,
    required this.seenCacheSize,
    required this.packetsForwarded,
    required this.packetsDeduped,
    required this.packetsRateLimited,
    required this.ephemeralIdHex,
    required this.gnssSyncAccuracyMs,
    required this.anchorCorrected,
    this.nearestAnchorName,
  });

  MeshTelemetry copyWith({
    int? batteryPct,
    bool? isCharging,
    RelayRole? relayRole,
    NetworkMode? networkMode,
    int? activeBlePeers,
    int? seenCacheSize,
    int? packetsForwarded,
    int? packetsDeduped,
    int? packetsRateLimited,
    String? ephemeralIdHex,
    bool? anchorCorrected,
    String? nearestAnchorName,
    bool clearAnchorName = false,
  }) {
    return MeshTelemetry(
      batteryPct: batteryPct ?? this.batteryPct,
      isCharging: isCharging ?? this.isCharging,
      relayRole: relayRole ?? this.relayRole,
      networkMode: networkMode ?? this.networkMode,
      activeBlePeers: activeBlePeers ?? this.activeBlePeers,
      seenCacheSize: seenCacheSize ?? this.seenCacheSize,
      packetsForwarded: packetsForwarded ?? this.packetsForwarded,
      packetsDeduped: packetsDeduped ?? this.packetsDeduped,
      packetsRateLimited: packetsRateLimited ?? this.packetsRateLimited,
      ephemeralIdHex: ephemeralIdHex ?? this.ephemeralIdHex,
      gnssSyncAccuracyMs: gnssSyncAccuracyMs,
      anchorCorrected: anchorCorrected ?? this.anchorCorrected,
      nearestAnchorName:
          clearAnchorName ? null : (nearestAnchorName ?? this.nearestAnchorName),
    );
  }
}

class AppNotification {
  final String id;
  final String title;
  final String body;
  final String conversationId;
  final bool isOfficial;
  final bool isSos;
  final DateTime createdAt;
  final bool read;

  const AppNotification({
    required this.id,
    required this.title,
    required this.body,
    required this.conversationId,
    required this.isOfficial,
    required this.isSos,
    required this.createdAt,
    required this.read,
  });

  AppNotification copyWith({bool? read}) {
    return AppNotification(
      id: id,
      title: title,
      body: body,
      conversationId: conversationId,
      isOfficial: isOfficial,
      isSos: isSos,
      createdAt: createdAt,
      read: read ?? this.read,
    );
  }
}

class LocalUserState {
  final String id;
  final String firstName;
  final String lastName;
  final GeoDelta4 delta;
  final double headingDeg;
  final bool ghostMode;
  final bool autoBatterySaver;
  final bool notificationsEnabled;
  final AppLanguage language;
  final bool flashSyncActive;
  final int flashHue;
  final String squadCode;
  final MedicalCard medicalCard;
  final bool needsOnboarding;

  const LocalUserState({
    required this.id,
    required this.firstName,
    required this.lastName,
    required this.delta,
    required this.headingDeg,
    required this.ghostMode,
    required this.autoBatterySaver,
    required this.notificationsEnabled,
    required this.language,
    required this.flashSyncActive,
    required this.flashHue,
    required this.squadCode,
    required this.medicalCard,
    this.needsOnboarding = false,
  });

  String get fullName => '$firstName $lastName'.trim();

  String get initials {
    final f = firstName.isNotEmpty ? firstName[0] : '';
    final l = lastName.isNotEmpty ? lastName[0] : '';
    final res = '$f$l'.toUpperCase();
    return res.isEmpty ? 'TU' : res;
  }

  LocalUserState copyWith({
    String? firstName,
    String? lastName,
    GeoDelta4? delta,
    double? headingDeg,
    bool? ghostMode,
    bool? autoBatterySaver,
    bool? notificationsEnabled,
    AppLanguage? language,
    bool? flashSyncActive,
    MedicalCard? medicalCard,
    bool? needsOnboarding,
  }) {
    return LocalUserState(
      id: id,
      firstName: firstName ?? this.firstName,
      lastName: lastName ?? this.lastName,
      delta: delta ?? this.delta,
      headingDeg: headingDeg ?? this.headingDeg,
      ghostMode: ghostMode ?? this.ghostMode,
      autoBatterySaver: autoBatterySaver ?? this.autoBatterySaver,
      notificationsEnabled: notificationsEnabled ?? this.notificationsEnabled,
      language: language ?? this.language,
      flashSyncActive: flashSyncActive ?? this.flashSyncActive,
      flashHue: flashHue,
      squadCode: squadCode,
      medicalCard: medicalCard ?? this.medicalCard,
      needsOnboarding: needsOnboarding ?? this.needsOnboarding,
    );
  }
}

class MeetingRecommendation {
  final int zoneId;
  final String zoneName;
  final GeoDelta4 delta;
  final int avgDistM;
  final int maxDistM;
  final int neighborDensity;
  final String? priorityFriendName;
  final Map<String, int> memberDistances;

  const MeetingRecommendation({
    required this.zoneId,
    required this.zoneName,
    required this.delta,
    required this.avgDistM,
    required this.maxDistM,
    required this.neighborDensity,
    this.priorityFriendName,
    required this.memberDistances,
  });
}

class ActiveMeeting {
  final String zoneName;
  final GeoDelta4 delta;
  final String proposedBy;
  final DateTime createdAt;

  const ActiveMeeting({
    required this.zoneName,
    required this.delta,
    required this.proposedBy,
    required this.createdAt,
  });
}

/// Incoming 1-scan QR friend request received over BLE / Mesh transport.
class PendingFriendRequest {
  final String contactId;
  final String name;
  final List<int> dhPublicKey;
  final List<int> signPublicKey;
  final String safetyCode;
  final DateTime receivedAt;

  const PendingFriendRequest({
    required this.contactId,
    required this.name,
    required this.dhPublicKey,
    required this.signPublicKey,
    required this.safetyCode,
    required this.receivedAt,
  });
}

class MeshSnapshot {
  final LocalUserState me;
  final List<FriendNode> friends;
  final List<FestivalZone> zones;
  final List<Conversation> conversations;
  final List<MeshMessage> messages;
  final AppNotification? activeBanner;
  final List<AppNotification> notifications;
  final ActiveMeeting? activeMeeting;
  final SosState sos;
  final MeshTelemetry telemetry;
  final List<PendingFriendRequest> pendingFriendRequests;

  const MeshSnapshot({
    required this.me,
    required this.friends,
    required this.zones,
    required this.conversations,
    required this.messages,
    this.activeBanner,
    required this.notifications,
    this.activeMeeting,
    required this.sos,
    required this.telemetry,
    this.pendingFriendRequests = const [],
  });
}
