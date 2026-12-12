import 'package:flutter/foundation.dart';

/// Where the mesh v1 transport is, in terms a person at the phone can act on.
enum MeshV1Phase {
  idle,
  starting,
  noPermission,
  bluetoothOff,
  unauthorized,
  unsupported,
  searching,
  connected,
  failed,
}

/// A snapshot of the mesh v1 transport, shown in the top bar and in the
/// diagnostics sheet. It holds counts only: no text, keys or addresses.
@immutable
class MeshV1Status {
  const MeshV1Status({
    this.phase = MeshV1Phase.idle,
    this.peers = 0,
    this.links = 0,
    this.framesOut = 0,
    this.framesIn = 0,
    this.packetsOut = 0,
    this.packetsIn = 0,
    this.statesOut = 0,
    this.statesIn = 0,
    this.stored = 0,
    this.rejected = '',
    this.error,
  });

  final MeshV1Phase phase;

  /// Phones connected directly, after the protocol's HELLO.
  final int peers;

  /// Bluetooth connections, before or after HELLO.
  final int links;
  final int framesOut, framesIn;

  /// The app's packets (messages, friend requests, SOS) handed to the mesh
  /// and delivered by it.
  final int packetsOut, packetsIn;

  /// State updates (positions, beacon) sent and received.
  final int statesOut, statesIn;

  /// Events the protocol core holds on this phone.
  final int stored;

  /// Events the protocol core refused, by reason, e.g. `future 12, expired 3`.
  /// `future` or `expired` on everything means the two phones' clocks differ
  /// by more than two minutes.
  final String rejected;
  final String? error;

  @override
  bool operator ==(Object other) =>
      other is MeshV1Status &&
      other.phase == phase &&
      other.peers == peers &&
      other.links == links &&
      other.framesOut == framesOut &&
      other.framesIn == framesIn &&
      other.packetsOut == packetsOut &&
      other.packetsIn == packetsIn &&
      other.statesOut == statesOut &&
      other.statesIn == statesIn &&
      other.stored == stored &&
      other.rejected == rejected &&
      other.error == error;

  @override
  int get hashCode => Object.hash(phase, peers, links, framesOut, framesIn,
      packetsOut, packetsIn, statesOut, statesIn, stored, rejected, error);
}

/// The running mesh v1 transport reports here. One transport per app.
final ValueNotifier<MeshV1Status> meshV1Status =
    ValueNotifier<MeshV1Status>(const MeshV1Status());
