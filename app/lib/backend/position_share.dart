import '../domain/geo.dart';
import '../domain/models.dart';

/// Decides when the user's encrypted position is worth broadcasting:
/// - Immediately after a real movement (>= [minMoveMeters]), bounded by [minInterval]
/// - At most once per [heartbeat] when standing still, avoiding 30s idle chatter.
class PositionShareThrottle {
  PositionShareThrottle({
    this.minInterval = const Duration(seconds: 10),
    this.heartbeat = const Duration(seconds: 60),
    this.minMoveMeters = 5,
  });

  final Duration minInterval;
  final Duration heartbeat;
  final int minMoveMeters;

  GeoDelta4? _lastDelta;
  DateTime? _lastAt;

  bool shouldSend(GeoDelta4 delta, DateTime now) {
    final lastAt = _lastAt;
    final lastDelta = _lastDelta;
    if (lastAt == null || lastDelta == null) return true;
    final elapsed = now.difference(lastAt);
    if (elapsed >= heartbeat) return true;
    return elapsed >= minInterval &&
        distanceMeters(lastDelta, delta) >= minMoveMeters;
  }

  void markSent(GeoDelta4 delta, DateTime now) {
    _lastDelta = delta;
    _lastAt = now;
  }

  void reset() {
    _lastDelta = null;
    _lastAt = null;
  }
}
