import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../domain/models.dart';
import 'mesh_transport.dart';

/// Where the user's own position comes from.
abstract class GnssSource {
  Stream<GeoDelta4?> get deltas;
  Future<void> start();
  Future<void> stop();
  void dispose();
}

/// Phone GPS through the native plugin (`MeshTransportPlugin`), without
/// starting that plugin's own radios.
class NativeGnssSource implements GnssSource {
  static const MethodChannel _method = MethodChannel('crowdhops/mesh_transport');
  static const EventChannel _events = EventChannel('crowdhops/mesh_events');

  final _ctrl = StreamController<GeoDelta4?>.broadcast();
  StreamSubscription<dynamic>? _sub;

  @override
  Stream<GeoDelta4?> get deltas => _ctrl.stream;

  @override
  Future<void> start() async {
    if (kIsWeb) return;
    _sub ??= _events.receiveBroadcastStream().listen(
      (event) {
        if (event is! Map || event['kind'] != 'gnss') return;
        final lat = (event['lat'] as num?)?.toDouble();
        final lng = (event['lng'] as num?)?.toDouble();
        if (!_ctrl.isClosed) {
          _ctrl.add(lat != null && lng != null ? gnssToDelta(lat, lng) : null);
        }
      },
      onError: (_) {},
    );
    try {
      await _method.invokeMethod<void>('startGnss');
    } catch (_) {
      // No native plugin (desktop, tests): the position stays manual.
    }
  }

  @override
  Future<void> stop() async {
    await _sub?.cancel();
    _sub = null;
    try {
      await _method.invokeMethod<void>('stopGnss');
    } catch (_) {}
  }

  @override
  void dispose() {
    _sub?.cancel();
    _ctrl.close();
  }
}
