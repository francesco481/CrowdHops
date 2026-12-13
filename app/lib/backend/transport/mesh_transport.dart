import 'dart:async';
import 'package:flutter/foundation.dart';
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

/// The transport could not store the packet: the caller keeps its copy and
/// tries again later.
class MeshPublishFailed implements Exception {
  const MeshPublishFailed();
}

/// What carries the app's beacons and packets between phones. Implemented by
/// the mesh v1 protocol over Bluetooth LE (`MeshV1Transport`) and by the
/// loopback simulator used on web, desktop and in tests.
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

  /// How far a packet this phone sent has got: [saved] in this phone's mesh
  /// journal, and how many neighbours confirmed they hold a copy ([custody]).
  /// Null when the transport cannot tell.
  ({bool saved, int custody})? packetProgress(String msgIdHex);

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
