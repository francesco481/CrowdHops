import 'dart:collection';
import 'dart:typed_data';
import '../../domain/geo.dart';
import '../../domain/models.dart';
import '../protocol/wire_codec.dart';

enum CrowdRegime {
  /// Off-peak / ~10,000 scattered attendees: DTN Store-Carry-Forward & high fanout.
  sparse,

  /// Moderate festival density (13..59 BLE neighbors).
  balanced,

  /// Headliner concert / ~100,000 packed crowd: Trickle suppression & Super-Node backoff.
  ultraDense,
}

class MeshRegimePolicy {
  final CrowdRegime regime;
  final int beaconIntervalMs;
  final int trickleK;
  final int maxRelayFanout;
  final int custodyCarrySeconds;
  final int defaultChatTtl;
  final int minRelayBatteryPct;

  const MeshRegimePolicy({
    required this.regime,
    required this.beaconIntervalMs,
    required this.trickleK,
    required this.maxRelayFanout,
    required this.custodyCarrySeconds,
    required this.defaultChatTtl,
    required this.minRelayBatteryPct,
  });

  static CrowdRegime classify(int activeNeighbors) {
    if (activeNeighbors <= 12) return CrowdRegime.sparse;
    if (activeNeighbors >= 60) return CrowdRegime.ultraDense;
    return CrowdRegime.balanced;
  }

  static MeshRegimePolicy forNeighbors(int activeNeighbors) {
    switch (classify(activeNeighbors)) {
      case CrowdRegime.sparse:
        return const MeshRegimePolicy(
          regime: CrowdRegime.sparse,
          beaconIntervalMs: 2000,
          trickleK: 5,
          maxRelayFanout: 6,
          custodyCarrySeconds: 900,
          defaultChatTtl: 8,
          minRelayBatteryPct: 30,
        );
      case CrowdRegime.balanced:
        return const MeshRegimePolicy(
          regime: CrowdRegime.balanced,
          beaconIntervalMs: 4000,
          trickleK: 3,
          maxRelayFanout: 3,
          custodyCarrySeconds: 300,
          defaultChatTtl: 6,
          minRelayBatteryPct: 45,
        );
      case CrowdRegime.ultraDense:
        return const MeshRegimePolicy(
          regime: CrowdRegime.ultraDense,
          beaconIntervalMs: 10000,
          trickleK: 2,
          maxRelayFanout: 2,
          custodyCarrySeconds: 120,
          defaultChatTtl: 4,
          minRelayBatteryPct: 60,
        );
    }
  }
}

enum IngressDecision {
  acceptLocalAndForward,
  acceptLocalOnly,
  dropDuplicate,
  dropRateLimited,
  dropInvalidSignature,
  dropExpiredTtl,
}

class _TokenBucket {
  double tokens;
  DateTime lastRefill;

  _TokenBucket(this.tokens, this.lastRefill);
}

class PeerRouteHint {
  final String peerId;
  final GeoDelta4? delta;
  final bool isRelayEligible;

  const PeerRouteHint({
    required this.peerId,
    this.delta,
    this.isRelayEligible = true,
  });
}

/// Smart Mesh Routing & Anti-Storm Engine implementing `docs/protocol/app-packets.md` §5:
/// - Strict P0 -> P1 -> P2 -> P3 outbound QoS scheduler
/// - Bounded 4,096-entry LRU deduplication
/// - Per-sender token-bucket rate limiter (bypassed for verified organizer alerts)
/// - Battery-aware relay hysteresis with P0/P1 emergency bypass above 5%
/// - Geo-directed peer forwarding + compact digest exchange
class MeshRouter {
  final int maxSeenCache;
  final int bucketCapacity;
  final double refillTokensPerSec;

  final LinkedHashSet<String> _seenIds = LinkedHashSet<String>();
  final Map<String, int> _overheardCounts = <String, int>{};
  final Map<String, _TokenBucket> _rateBuckets = <String, _TokenBucket>{};
  final List<List<WireMeshPacket>> _qosQueues = List.generate(
    QoSPriority.values.length,
    (_) => <WireMeshPacket>[],
  );

  int packetsDeduped = 0;
  int packetsRateLimited = 0;
  int packetsInvalidSignature = 0;
  int packetsSuppressedTrickle = 0;
  int packetsForwarded = 0;

  MeshRouter({
    this.maxSeenCache = 4096,
    this.bucketCapacity = 10,
    this.refillTokensPerSec = 0.25, // ~15 packets/min sustained per sender
  });

  int get seenCacheSize => _seenIds.length;

  int get pendingOutboundCount =>
      _qosQueues.fold<int>(0, (sum, q) => sum + q.length);

  void seedSeenIds(Iterable<String> hexIds) {
    for (final id in hexIds) {
      _markSeen(id);
    }
  }

  void resetAllState() {
    _seenIds.clear();
    _overheardCounts.clear();
    _rateBuckets.clear();
    for (final lane in _qosQueues) {
      lane.clear();
    }
  }

  bool hasSeen(String msgIdHex) => _seenIds.contains(msgIdHex);

  void _markSeen(String msgIdHex) {
    if (_seenIds.contains(msgIdHex)) {
      _seenIds.remove(msgIdHex);
      _seenIds.add(msgIdHex);
      return;
    }
    if (_seenIds.length >= maxSeenCache) {
      _seenIds.remove(_seenIds.first);
    }
    _seenIds.add(msgIdHex);
  }

  bool _allowSender(String senderKeyIdHex, DateTime now) {
    final bucket = _rateBuckets.putIfAbsent(
      senderKeyIdHex,
      () => _TokenBucket(bucketCapacity.toDouble(), now),
    );
    final elapsedSec =
        (now.difference(bucket.lastRefill).inMilliseconds / 1000.0)
            .clamp(0.0, 3600.0);
    bucket.tokens =
        (bucket.tokens + elapsedSec * refillTokensPerSec).clamp(0.0, bucketCapacity.toDouble());
    bucket.lastRefill = now;
    if (bucket.tokens >= 1.0) {
      bucket.tokens -= 1.0;
      return true;
    }
    return false;
  }

  bool shouldForwardPacket({
    required WireMeshPacket packet,
    required RelayRole relayRole,
    required int batteryPct,
    required bool isCharging,
    int activeNeighbors = 20,
  }) {
    if (packet.ttl <= 0) return false;
    final isEmergency = packet.priority == QoSPriority.criticalP0 ||
        packet.priority == QoSPriority.highP1;
    if (isEmergency) {
      return isCharging || batteryPct > 5;
    }
    if (relayRole == RelayRole.lastBreath) return false;
    final policy = MeshRegimePolicy.forNeighbors(activeNeighbors);
    return isCharging || batteryPct >= policy.minRelayBatteryPct;
  }

  /// Processes an inbound decoded packet, enforces dedup, Trickle suppression,
  /// rate limiting, and adaptive Sparse/UltraDense relay policy.
  IngressDecision evaluateInbound({
    required WireMeshPacket packet,
    required bool signatureVerified,
    required RelayRole relayRole,
    required int batteryPct,
    required bool isCharging,
    int activeNeighbors = 20,
    DateTime? now,
  }) {
    final ts = now ?? DateTime.now();
    final msgId = packet.msgIdHex;
    final policy = MeshRegimePolicy.forNeighbors(activeNeighbors);

    if (hasSeen(msgId)) {
      packetsDeduped++;
      final heard = (_overheardCounts[msgId] ?? 1) + 1;
      _overheardCounts[msgId] = heard;

      // Trickle suppression: in dense crowds (k=2), if >=k neighbors already relayed
      // a P2/P3 packet while it's queued, drop our redundant retransmission.
      final isNormalOrBg = packet.priority == QoSPriority.normalP2 ||
          packet.priority == QoSPriority.backgroundP3;
      if (isNormalOrBg && heard >= policy.trickleK) {
        final lane = _qosQueues[packet.priority.index];
        final prevLen = lane.length;
        lane.removeWhere((p) => p.msgIdHex == msgId);
        if (lane.length < prevLen) {
          packetsSuppressedTrickle++;
        }
      }
      return IngressDecision.dropDuplicate;
    }

    if (WireMeshPacket.requiresSignature(packet.type) && !signatureVerified) {
      packetsInvalidSignature++;
      return IngressDecision.dropInvalidSignature;
    }

    final isVerifiedOrganizerAlert =
        packet.type == PacketType.officialAlert && signatureVerified;
    if (!isVerifiedOrganizerAlert && !_allowSender(packet.senderKeyIdHex, ts)) {
      packetsRateLimited++;
      return IngressDecision.dropRateLimited;
    }

    _markSeen(msgId);
    _overheardCounts[msgId] = 1;

    if (packet.ttl <= 0) {
      return IngressDecision.dropExpiredTtl;
    }

    final forward = shouldForwardPacket(
      packet: packet,
      relayRole: relayRole,
      batteryPct: batteryPct,
      isCharging: isCharging,
      activeNeighbors: activeNeighbors,
    );
    if (forward && packet.ttl > 1) {
      var forwarded = packet.copyForwarded();
      final isNormalOrBg = packet.priority == QoSPriority.normalP2 ||
          packet.priority == QoSPriority.backgroundP3;
      if (isNormalOrBg && forwarded.ttl > policy.defaultChatTtl) {
        forwarded = WireMeshPacket(
          version: forwarded.version,
          type: forwarded.type,
          priority: forwarded.priority,
          ttl: policy.defaultChatTtl,
          hopCount: forwarded.hopCount,
          msgIdBytes: forwarded.msgIdBytes,
          senderKeyId: forwarded.senderKeyId,
          timestampSec: forwarded.timestampSec,
          geoHint: forwarded.geoHint,
          payload: forwarded.payload,
          signature: forwarded.signature,
        );
      }
      enqueueOutbound(forwarded);
      packetsForwarded++;
      return IngressDecision.acceptLocalAndForward;
    }
    return IngressDecision.acceptLocalOnly;
  }

  /// Enqueues an outbound packet into its QoS lane (with dedup guard).
  void enqueueOutbound(WireMeshPacket packet, {bool markAsSeen = true}) {
    if (markAsSeen) {
      _markSeen(packet.msgIdHex);
    }
    final lane = _qosQueues[packet.priority.index];
    if (lane.any((p) => p.msgIdHex == packet.msgIdHex)) return;
    lane.add(packet);
  }

  /// Removes packets that must no longer leave this phone.
  void removeOutboundIds(Set<String> msgIds) {
    for (final lane in _qosQueues) {
      lane.removeWhere((packet) => msgIds.contains(packet.msgIdHex));
    }
  }

  /// Drains up to [maxCount] packets strictly ordered P0 -> P1 -> P2 -> P3.
  List<WireMeshPacket> drainOutbound({int maxCount = 8}) {
    final result = <WireMeshPacket>[];
    for (final lane in _qosQueues) {
      while (lane.isNotEmpty && result.length < maxCount) {
        result.add(lane.removeAt(0));
      }
      if (result.length >= maxCount) break;
    }
    return result;
  }

  /// Geo-directed forwarding (greedy progress toward `geoHint`, bounded fanout fallback).
  List<PeerRouteHint> selectForwardPeers({
    required WireMeshPacket packet,
    required GeoDelta4 myDelta,
    required List<PeerRouteHint> peers,
    int maxFanout = 3,
  }) {
    if (peers.isEmpty) return const [];
    if (!packet.hasValidGeoHint ||
        packet.priority == QoSPriority.criticalP0 ||
        packet.priority == QoSPriority.highP1) {
      return peers.take(maxFanout).toList();
    }

    final myDist = distanceMeters(myDelta, packet.geoHint);
    final closer = <({int dist, PeerRouteHint peer})>[];
    final fallback = <PeerRouteHint>[];

    for (final p in peers) {
      final pd = p.delta;
      if (pd != null &&
          pd.dx != kGhostCoordSentinel &&
          pd.dy != kGhostCoordSentinel) {
        final d = distanceMeters(pd, packet.geoHint);
        if (d < myDist) {
          closer.add((dist: d, peer: p));
          continue;
        }
      }
      fallback.add(p);
    }

    if (closer.isNotEmpty) {
      closer.sort((a, b) => a.dist.compareTo(b.dist));
      return closer.take(maxFanout).map((e) => e.peer).toList();
    }
    return fallback.take(maxFanout).toList();
  }

  /// Encodes up to [maxIds] recent 8-byte `msgId`s for encounter digest sync.
  Uint8List encodeRecentDigest({int maxIds = 16}) {
    final recent = _seenIds.toList();
    final take = recent.length > maxIds
        ? recent.sublist(recent.length - maxIds)
        : recent;
    final out = Uint8List(1 + take.length * 8);
    out[0] = take.length;
    for (var i = 0; i < take.length; i++) {
      final bytes = WireCodec.hexToBytes(take[i]);
      out.setRange(1 + i * 8, 1 + (i + 1) * 8, bytes);
    }
    return out;
  }

  static Set<String> decodeDigest(Uint8List digestBytes) {
    if (digestBytes.isEmpty) return const {};
    final count = digestBytes[0];
    final out = <String>{};
    for (var i = 0; i < count; i++) {
      final start = 1 + i * 8;
      if (start + 8 > digestBytes.length) break;
      out.add(WireCodec.bytesToHex(digestBytes.sublist(start, start + 8)));
    }
    return out;
  }
}
