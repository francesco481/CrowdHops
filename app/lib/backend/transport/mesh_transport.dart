import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';
import '../../domain/geo.dart';
import '../../domain/models.dart';
import '../protocol/wire_codec.dart';

class InboundBeaconEvent {
  final String peerId;
  final BeaconFrame frame;
  final int rssi;

  const InboundBeaconEvent({
    required this.peerId,
    required this.frame,
    required this.rssi,
  });
}

class InboundPacketEvent {
  final String peerId;
  final Uint8List rawPacket;

  const InboundPacketEvent({
    required this.peerId,
    required this.rawPacket,
  });
}

/// Transport-layer contract implemented by both real native hardware (Android Nearby/BLE
/// and iOS Multipeer/CoreBluetooth) and the loopback wire simulator.
abstract class MeshTransport {
  Stream<InboundBeaconEvent> get inboundBeacons;
  Stream<InboundPacketEvent> get inboundPackets;
  Stream<int> get peerCountStream;
  /// A null update means GPS has no fix within the festival area.
  Stream<GeoDelta4?> get gnssDeltaStream;

  bool get isNativeHardware;
  int get connectedPeerCount;

  Future<bool> requestPermissions();
  Future<void> start({required String displayName});
  Future<void> stop();
  Future<void> updateLocalBeacon(Uint8List beaconFrame18);

  /// [slot] names state that only matters in its latest version (a position).
  /// A transport that stores packets replaces the previous packet of the same
  /// slot; the radio transports ignore it.
  Future<void> broadcastPacket(Uint8List packetBytes, {String? slot});
  Future<void> sendPacketToPeer(
    String peerId,
    Uint8List packetBytes, {
    String? slot,
  });
  void dispose();
}

/// GPS coordinates as metres east and north of the festival anchor.
GeoDelta4? gnssToDelta(double lat, double lng) {
  if (!lat.isFinite || !lng.isFinite) return null;
  final delta = latLngToDelta(LatLng(lat, lng));
  // The wire format cannot represent fixes outside the festival area.
  if (delta.dx.abs() == 32767 || delta.dy.abs() == 32767) return null;
  return delta;
}

/// Native MethodChannel/EventChannel bridge to:
/// - Android: Google Nearby Connections (`P2P_CLUSTER`) + Android BLE GATT/Advertising + LocationManager
/// - iOS: Apple MultipeerConnectivity (`_crowdhops`) + CoreBluetooth GATT/Advertising + CoreLocation
class NativePlatformMeshTransport implements MeshTransport {
  static const MethodChannel _method = MethodChannel('crowdhops/mesh_transport');
  static const EventChannel _events = EventChannel('crowdhops/mesh_events');

  final _beaconCtrl = StreamController<InboundBeaconEvent>.broadcast();
  final _packetCtrl = StreamController<InboundPacketEvent>.broadcast();
  final _peerCountCtrl = StreamController<int>.broadcast();
  final _gnssCtrl = StreamController<GeoDelta4?>.broadcast();

  StreamSubscription<dynamic>? _sub;
  int _peerCount = 0;
  bool _started = false;

  @override
  Stream<InboundBeaconEvent> get inboundBeacons => _beaconCtrl.stream;

  @override
  Stream<InboundPacketEvent> get inboundPackets => _packetCtrl.stream;

  @override
  Stream<int> get peerCountStream => _peerCountCtrl.stream;

  @override
  Stream<GeoDelta4?> get gnssDeltaStream => _gnssCtrl.stream;

  @override
  bool get isNativeHardware => !kIsWeb;

  @override
  int get connectedPeerCount => _peerCount;

  @override
  Future<bool> requestPermissions() async {
    if (kIsWeb) return false;
    try {
      final granted = await _method.invokeMethod<bool>('requestPermissions');
      return granted ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> start({required String displayName}) async {
    if (_started || kIsWeb) return;
    _sub = _events.receiveBroadcastStream().listen(
      _handleNativeEvent,
      onError: (_) {},
    );
    try {
      if (defaultTargetPlatform == TargetPlatform.android) {
        // Android grants Bluetooth, nearby-device and location access only
        // when asked; without it the radios stay silent.
        await requestPermissions()
            .timeout(const Duration(minutes: 2), onTimeout: () => false);
      }
      await _method.invokeMethod<void>('start', {'displayName': displayName});
      _started = true;
    } on MissingPluginException {
      _started = false;
    }
  }

  void _handleNativeEvent(dynamic event) {
    if (event is! Map) return;
    final kind = event['kind'] as String?;
    switch (kind) {
      case 'beacon':
        final raw = event['bytes'];
        if (raw is Uint8List && raw.length == kBeaconFrameBytes) {
          try {
            final frame = BeaconFrame.decode(raw);
            _beaconCtrl.add(
              InboundBeaconEvent(
                peerId: (event['peerId'] as String?) ?? frame.ephemeralIdHex,
                frame: frame,
                rssi: (event['rssi'] as int?) ?? -65,
              ),
            );
          } catch (_) {}
        }
        break;
      case 'packet':
        final raw = event['bytes'];
        if (raw is Uint8List) {
          _packetCtrl.add(
            InboundPacketEvent(
              peerId: (event['peerId'] as String?) ?? 'ble-peer',
              rawPacket: raw,
            ),
          );
        }
        break;
      case 'peers':
        final count = (event['count'] as int?) ?? 0;
        _peerCount = count;
        _peerCountCtrl.add(count);
        break;
      case 'gnss':
        final lat = (event['lat'] as num?)?.toDouble();
        final lng = (event['lng'] as num?)?.toDouble();
        _gnssCtrl.add(lat != null && lng != null ? gnssToDelta(lat, lng) : null);
        break;
    }
  }

  @override
  Future<void> stop() async {
    if (!_started) return;
    _started = false;
    await _sub?.cancel();
    _sub = null;
    try {
      await _method.invokeMethod<void>('stop');
    } catch (_) {}
  }

  @override
  Future<void> updateLocalBeacon(Uint8List beaconFrame18) async {
    if (!_started || kIsWeb) return;
    try {
      await _method.invokeMethod<void>('updateBeacon', {'bytes': beaconFrame18});
    } catch (_) {}
  }

  @override
  Future<void> broadcastPacket(Uint8List packetBytes, {String? slot}) async {
    if (!_started || kIsWeb) return;
    try {
      await _method.invokeMethod<void>('broadcastPacket', {'bytes': packetBytes});
    } catch (_) {}
  }

  @override
  Future<void> sendPacketToPeer(
    String peerId,
    Uint8List packetBytes, {
    String? slot,
  }) async {
    if (!_started || kIsWeb) return;
    try {
      await _method.invokeMethod<void>('sendPacketToPeer', {
        'peerId': peerId,
        'bytes': packetBytes,
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    _sub?.cancel();
    _beaconCtrl.close();
    _packetCtrl.close();
    _peerCountCtrl.close();
    _gnssCtrl.close();
  }
}
