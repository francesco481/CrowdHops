import 'dart:convert';

import '../domain/geo.dart';
import '../domain/models.dart';

/// What a phone tells its friends and groups about where it is. It travels
/// only inside an encrypted payload: a group message (squad key) or a direct
/// message (per-friend key). Strangers relay it without being able to read it.
class SharedPosition {
  final GeoDelta4 delta;
  final int batteryPct;

  /// Key id of the sender's identity, the same one their QR code carries.
  final String keyIdHex;
  final String name;

  const SharedPosition({
    required this.delta,
    required this.batteryPct,
    required this.keyIdHex,
    required this.name,
  });

  /// Group messages mark a position with this subtype (0 chat, 1 meeting,
  /// 2 quick status).
  static const int squadSubtype = 3;

  /// A direct message that starts with this control character is a position,
  /// not chat text. A typed message cannot start with it.
  static const String dmPrefix = '\u0001';

  static const String _tag = 'p1';
  static const int _maxNameBytes = 40;

  /// `p1|dx|dy|battery|keyId|name`, at most 86 bytes.
  String encode() {
    final cleanName = _fitUtf8(name.replaceAll('|', ' ').trim(), _maxNameBytes);
    return '$_tag|${delta.dx}|${delta.dy}|${batteryPct.clamp(0, 100)}|$keyIdHex|$cleanName';
  }

  /// Null for anything that is not a well-formed position.
  static SharedPosition? tryParse(String text) {
    final parts = text.split('|');
    if (parts.length != 6 || parts[0] != _tag) return null;
    final dx = int.tryParse(parts[1]);
    final dy = int.tryParse(parts[2]);
    final battery = int.tryParse(parts[3]);
    final keyIdHex = parts[4];
    if (dx == null || dy == null || battery == null) return null;
    if (dx.abs() > 32767 || dy.abs() > 32767) return null;
    if (!RegExp(r'^[0-9a-f]{8,64}$').hasMatch(keyIdHex)) return null;
    return SharedPosition(
      delta: GeoDelta4(dx: dx, dy: dy),
      batteryPct: battery.clamp(0, 100),
      keyIdHex: keyIdHex,
      name: parts[5].trim().isEmpty ? 'Prieten' : parts[5].trim(),
    );
  }

  static String _fitUtf8(String value, int maxBytes) {
    var out = value;
    while (utf8.encode(out).length > maxBytes) {
      out = out.substring(0, out.length - 1);
    }
    return out;
  }
}

/// Decides when a position is worth sending again: after a real move, but not
/// more often than [minInterval], and at least every [heartbeat] so friends
/// know the phone is still there.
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

  /// Forget the last send, so the next position goes out at once.
  void reset() {
    _lastDelta = null;
    _lastAt = null;
  }
}
