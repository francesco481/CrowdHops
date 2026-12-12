part of '../local_mesh_service.dart';

/// How crowded each festival zone is, estimated passively from what the
/// phones around report (beacons and zone pulses), friends or not.
mixin _Zones on _ServiceState {
  /// How long one phone's report about a zone counts.
  static const Duration _zoneDensityWindow = Duration(minutes: 5);

  int _nearestZoneId(GeoDelta4 delta) {
    if (_snapshot.zones.isEmpty) return 1;
    var best = _snapshot.zones.first;
    var bestDist = distanceMeters(delta, best.delta);
    for (var i = 1; i < _snapshot.zones.length; i++) {
      final z = _snapshot.zones[i];
      final d = distanceMeters(delta, z.delta);
      if (d < bestDist) {
        bestDist = d;
        best = z;
      }
    }
    return best.id;
  }

  bool _recordZoneObservation({
    required int zoneId,
    required String peerId,
    required int neighborCount,
    required DateTime now,
  }) {
    if (!_snapshot.zones.any((z) => z.id == zoneId)) return false;
    final zoneMap = _zonePeerCounts[zoneId] ??= {};
    final clamped = neighborCount.clamp(0, 255);
    final prev = zoneMap[peerId];
    zoneMap[peerId] = (count: clamped, at: now);
    return prev == null || prev.count != clamped || now.difference(prev.at).inSeconds >= 5;
  }

  List<FestivalZone>? _computeUpdatedZones(DateTime now) {
    var anyChanged = false;
    final nextZones = _snapshot.zones.map((z) {
      final peers = _zonePeerCounts[z.id];
      if (peers != null) {
        peers.removeWhere((_, v) => now.difference(v.at) > _zoneDensityWindow);
      }
      if (peers == null || peers.isEmpty) {
        if (_requireOnboarding && z.neighborDensity != 0) {
          anyChanged = true;
          return z.copyWith(neighborDensity: 0);
        }
        return z;
      }
      var maxReported = 0;
      for (final obs in peers.values) {
        if (obs.count > maxReported) maxReported = obs.count;
      }
      final estDensity =
          maxReported > 0 ? math.max(maxReported + 1, peers.length) : peers.length;
      if (estDensity != z.neighborDensity) {
        anyChanged = true;
        return z.copyWith(neighborDensity: estDensity);
      }
      return z;
    }).toList();
    return anyChanged ? nextZones : null;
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
    );
    notifyListeners();
  }
}
