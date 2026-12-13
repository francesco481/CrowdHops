import 'dart:math' as math;
import 'package:latlong2/latlong.dart';
import 'models.dart';

/// The reference point of every position: Romexpo, București. Positions
/// travel as metres east and north of it, so every phone in a mesh must use
/// the same anchor.
const festivalAnchorLat = 44.477000;
const festivalAnchorLng = 26.065800;

LatLng deltaToLatLng(GeoDelta4 delta) {
  final lat = festivalAnchorLat + delta.dy / 110574.0;
  final metersPerDegLon = 111320.0 * math.cos(festivalAnchorLat * math.pi / 180.0);
  final lng = festivalAnchorLng + delta.dx / metersPerDegLon;
  return LatLng(lat, lng);
}

GeoDelta4 latLngToDelta(LatLng pos) {
  final dy = (pos.latitude - festivalAnchorLat) * 110574.0;
  final metersPerDegLon = 111320.0 * math.cos(festivalAnchorLat * math.pi / 180.0);
  final dx = (pos.longitude - festivalAnchorLng) * metersPerDegLon;
  return clampGeoDelta4(dx, dy);
}

int distanceMeters(GeoDelta4 a, GeoDelta4 b) {
  final dx = (b.dx - a.dx).toDouble();
  final dy = (b.dy - a.dy).toDouble();
  return math.sqrt(dx * dx + dy * dy).round();
}

/// Bearing clockwise from North (0 = North, 90 = East).
double bearingDegrees(GeoDelta4 from, GeoDelta4 to) {
  final dx = (to.dx - from.dx).toDouble();
  final dy = (to.dy - from.dy).toDouble();
  final rad = math.atan2(dx, dy);
  return (rad * 180.0 / math.pi + 360.0) % 360.0;
}

double relativeAngleDeg(GeoDelta4 from, GeoDelta4 to, double headingDeg) {
  return (bearingDegrees(from, to) - headingDeg + 360.0) % 360.0;
}

String cardinalDirection(double deg, {bool isEn = false}) {
  final dirs = isEn
      ? const ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW']
      : const ['N', 'NE', 'E', 'SE', 'S', 'SV', 'V', 'NV'];
  final idx = (((deg % 360) + 360) % 360 / 45.0).round() % 8;
  return dirs[idx];
}

GeoDelta4 clampGeoDelta4(num dx, num dy) {
  return GeoDelta4(
    dx: dx.round().clamp(-32767, 32767),
    dy: dy.round().clamp(-32767, 32767),
  );
}

/// Hysteresis relay selection matching docs/protocol/app-packets.md:
/// ON >=45% or charging, OFF <=30%, Last Breath <=15%.
RelayRole computeRelayRole(
  int batteryPct,
  bool isCharging,
  RelayRole previousRole,
) {
  if (batteryPct <= 15 && !isCharging) {
    return RelayRole.lastBreath;
  }
  if (isCharging || batteryPct >= 45) {
    return RelayRole.relay;
  }
  if (batteryPct <= 30) {
    return RelayRole.leaf;
  }
  return previousRole == RelayRole.lastBreath ? RelayRole.leaf : previousRole;
}

String formatAgeSeconds(DateTime lastSeen, DateTime now, {bool isEn = false}) {
  final sec = math.max(0, now.difference(lastSeen).inSeconds);
  if (sec < 5) return isEn ? 'now' : 'acum';
  if (sec < 60) return isEn ? '${sec}s ago' : 'acum ${sec}s';
  final min = sec ~/ 60;
  return isEn ? '${min}m ago' : 'acum ${min}m';
}

/// Scores candidate festival spots by minimax distance fairness,
/// low crowd density (easier to spot each other), and low-battery priority.
/// Only participants with an active, non-Ghost location are included.
List<MeetingRecommendation> computeSmartMeetings(
  LocalUserState me,
  List<FriendNode> friends,
  List<FestivalZone> zones, {
  bool includeMe = true,
  bool requireActiveFix = false,
}) {
  final participants = <(String, GeoDelta4, int)>[
    if (includeMe && !me.ghostMode)
      (me.firstName.isEmpty ? 'Tu' : me.firstName, me.delta, 100),
    for (final f in friends)
      if (!f.isLostPhone &&
          !f.isGhost &&
          (!requireActiveFix || f.positionUpdatedAt != null))
        (f.name, f.delta, f.batteryPct),
  ];

  if (participants.isEmpty) {
    return const <MeetingRecommendation>[];
  }

  final scored = <(double, MeetingRecommendation)>[];
  for (final z in zones) {
    if (z.kind == ZoneKind.medical) continue;
    final dists = <String, int>{};
    var sum = 0;
    var maxD = 0;
    var lowBatPenalty = 0.0;
    String? priorityFriend;

    for (final p in participants) {
      final d = distanceMeters(p.$2, z.delta);
      dists[p.$1] = d;
      sum += d;
      if (d > maxD) maxD = d;
      if (p.$3 <= 15) {
        lowBatPenalty += d * 0.65;
        if (d <= 150) priorityFriend ??= p.$1;
      }
    }

    final avgD = (sum / participants.length).round();
    final crowdPenalty = z.neighborDensity * 1.35;
    final score = 0.55 * maxD + 0.45 * avgD + crowdPenalty + lowBatPenalty;

    scored.add((
      score,
      MeetingRecommendation(
        zoneId: z.id,
        zoneName: z.name,
        delta: z.delta,
        avgDistM: avgD,
        maxDistM: maxD,
        neighborDensity: z.neighborDensity,
        priorityFriendName: priorityFriend,
        memberDistances: dists,
      ),
    ));
  }

  scored.sort((a, b) => a.$1.compareTo(b.$1));
  return scored.map((e) => e.$2).toList();
}
