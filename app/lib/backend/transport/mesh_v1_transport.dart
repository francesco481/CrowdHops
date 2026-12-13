// The app's packets and beacons carried by the team's own offline mesh
// protocol (docs/protocol/mesh-v1.md, Dart core `mesh_core`), over the
// native BLE links in mesh_v1_ble.dart.
//
// This file is never imported on the web: `mesh_core` uses dart:io. Go through
// mesh_v1_factory.dart.
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:mesh_core/mesh_core.dart' as core;

import '../../domain/models.dart';
import '../protocol/wire_codec.dart';
import 'gnss_source.dart';
import 'mesh_transport.dart';

/// The radio links under the protocol core. The BLE implementation is
/// [MeshV1BleLinks]; tests join cores in memory.
abstract class MeshV1Links {
  Future<void> start();
  Future<void> stop();

  /// Phones connected directly, counted once each.
  int get uniquePeers;

  /// `on`, `off`, `unauthorized`, `unsupported` or `unknown`.
  String get radioState => 'on';

}

/// Every phone with the app is in this group, so every phone carries every
/// packet. Its key is public on purpose: the group is only the envelope. What
/// is inside is already encrypted or signed by the app (docs/protocol/app-packets.md §4).
core.Group meshV1CarrierGroup() => core.Group(
      gid: core.sha256([core.L('crowdhops carrier group v1')]).sublist(0, 16),
      admin: Uint8List(32),
      cur: 1,
      epochs: {1: core.Epoch(core.sha256([core.L('crowdhops carrier key v1')]), 0)},
      open: true,
    );

class MeshV1Transport implements MeshTransport {
  MeshV1Transport({
    required Future<core.MeshNode> Function(core.Hooks hooks) openNode,
    required MeshV1Links Function(core.MeshNode node) links,
    Future<bool> Function()? askPermissions,
    Future<bool> Function()? hasPermissions,
    GnssSource? gnss,
    this.retryEvery = const Duration(seconds: 5),
    this.positionGap = const Duration(milliseconds: 300),
    this.beaconGap = const Duration(seconds: 2),
    this.pollEvery = const Duration(seconds: 1),
  })  : _openNode = openNode,
        _makeLinks = links,
        _askPermissions = askPermissions,
        _hasPermissions = hasPermissions,
        _gnss = gnss;

  /// While the mesh is not running (no permission yet, Bluetooth off, an
  /// error), it is tried again this often, without asking the user anything.
  final Duration retryEvery;

  /// The copies of one position update (one per group and per friend) arrive
  /// one after another; they are sent together after this pause.
  final Duration positionGap;

  /// A change of the beacon alone waits this long before it is sent.
  final Duration beaconGap;

  /// How often the number of connected phones is read.
  final Duration pollEvery;

  /// A position that was not refreshed for this long is no longer sent.
  static const Duration slotLife = Duration(seconds: 30);

  /// The state event must fit one envelope (1984 bytes with its overhead).
  static const int _maxStateBytes = 1700;
  static const int _maxPending = 64;
  static const int _maxInboundIds = 8192;
  static const int _kindPacket = 1;
  static const int _kindBeacon = 2;

  final Future<core.MeshNode> Function(core.Hooks hooks) _openNode;
  final MeshV1Links Function(core.MeshNode node) _makeLinks;
  final Future<bool> Function()? _askPermissions;
  final Future<bool> Function()? _hasPermissions;
  final GnssSource? _gnss;

  bool _starting = false;
  DateTime _lastTry = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime? _radioDownSince;

  final _beaconCtrl = StreamController<InboundBeaconEvent>.broadcast();
  final _packetCtrl = StreamController<InboundPacketEvent>.broadcast();
  final _peerCountCtrl = StreamController<int>.broadcast();

  core.MeshNode? _node;
  MeshV1Links? _links;
  String _gid = '';

  /// Message ids that arrived from the mesh. The router asks to forward
  /// them; the protocol core already does.
  final Set<String> _inboundMsgIds = {};
  final List<({Uint8List bytes, String msgId})> _pending = [];

  /// The protocol core's event id for each packet this phone sent, by the
  /// packet's own id: what [packetProgress] asks the core about.
  static const int _maxEventIds = 256;
  final Map<String, String> _eventIds = {};

  /// The latest packet per slot (a position copy), with the time it was set.
  final Map<String, ({Uint8List bytes, DateTime at})> _slots = {};
  Uint8List? _beacon;
  Timer? _stateTimer;
  DateTime? _stateDue;
  Timer? _poll;

  int _peers = 0;
  bool _started = false;
  bool _disposed = false;

  /// The protocol core, for diagnostics and tests.
  core.MeshNode? get node => _node;

  @override
  Stream<InboundBeaconEvent> get inboundBeacons => _beaconCtrl.stream;

  @override
  Stream<InboundPacketEvent> get inboundPackets => _packetCtrl.stream;

  @override
  Stream<int> get peerCountStream => _peerCountCtrl.stream;

  @override
  Stream<GeoDelta4?> get gnssDeltaStream =>
      _gnss?.deltas ?? const Stream<GeoDelta4?>.empty();

  @override
  bool get isNativeHardware => true;

  @override
  int get connectedPeerCount => _peers;

  /// Asks the user, then starts the mesh if it was waiting for the answer.
  @override
  Future<bool> requestPermissions() async {
    final granted = await _askPermissions?.call() ?? true;
    if (granted && _started && _node == null) unawaited(_tryStart(prompt: false));
    return granted;
  }

  @override
  Future<void> start({required String displayName}) async {
    if (_started || _disposed) return;
    _started = true;
    unawaited(_gnss?.start());
    _poll = Timer.periodic(pollEvery, (_) => _everyPoll());
    await _tryStart(prompt: true);
  }

  /// Opens the protocol core and the radio links. Safe to call again: it
  /// does nothing while running or while another attempt is under way.
  Future<void> _tryStart({required bool prompt}) async {
    if (_disposed || !_started || _starting || _node != null) return;
    _starting = true;
    _lastTry = DateTime.now();
    try {
      final allowed = prompt
          ? await (_askPermissions?.call() ?? Future.value(true))
          : await (_hasPermissions?.call() ?? Future.value(true));
      if (!allowed) return; // tried again from _everyPoll
      final hooks = core.Hooks()..onDisplay = _onDisplay;
      final node = await _openNode(hooks);
      if (_disposed) return;
      final carrier = meshV1CarrierGroup();
      _gid = carrier.gidHex;
      if (!node.groups.containsKey(_gid)) node.joinGroup(carrier);
      _node = node;
      final links = _makeLinks(node);
      _links = links;
      await links.start();
      // Location permission is granted by now on Android; ask the GPS again.
      unawaited(_gnss?.start());
      // Say "nobody yet" once, so the app does not keep a count it started with.
      if (!_peerCountCtrl.isClosed) _peerCountCtrl.add(_peers);
      _everyPoll();

      final pending = List.of(_pending);
      _pending.clear();
      for (final p in pending) {
        unawaited(_sendApp(p.bytes, msgId: p.msgId));
      }
      if (_beacon != null || _slots.isNotEmpty) _scheduleState(positionGap);
    } catch (error) {
      debugPrint('CrowdHops: mesh v1 did not start (${error.runtimeType}: $error)');
      _node = null;
      _links = null;
    } finally {
      _starting = false;
    }
  }

  @override
  Future<void> stop() async {
    if (!_started) return;
    _started = false;
    _poll?.cancel();
    _stateTimer?.cancel();
    _stateTimer = null;
    _stateDue = null;
    try {
      await _links?.stop();
    } catch (_) {}
    _links = null;
    _node = null;
    _setPeers(0);
    await _gnss?.stop();
  }

  void _everyPoll() {
    if (_disposed || !_started) return;
    final links = _links;
    final now = DateTime.now();
    if (_node == null || links == null) {
      // Not running: no permission yet, or the start failed. Try again.
      if (!_starting && now.difference(_lastTry) >= retryEvery) {
        unawaited(_tryStart(prompt: false));
      }
      return;
    }
    _setPeers(links.uniquePeers);
    if (links.radioState == 'on') {
      _radioDownSince = null;
    } else {
      // Bluetooth was off or not ready when the radio started: start it
      // again from time to time, so that turning Bluetooth on is enough.
      _radioDownSince ??= now;
      if (now.difference(_radioDownSince!) >= retryEvery) {
        _radioDownSince = now;
        unawaited(_restartLinks(links));
      }
    }
  }

  Future<void> _restartLinks(MeshV1Links links) async {
    try {
      await links.stop();
      if (_disposed || !identical(links, _links)) return;
      await links.start();
    } catch (error) {
      debugPrint('CrowdHops: mesh v1 radio restart failed (${error.runtimeType})');
    }
  }

  void _setPeers(int peers) {
    if (peers == _peers) return;
    _peers = peers;
    if (!_peerCountCtrl.isClosed) _peerCountCtrl.add(peers);
  }

  // ---- inbound ------------------------------------------------------------

  void _onDisplay(core.MeshNode node, Map<String, dynamic> event) {
    if (_disposed || event['gid'] != _gid) return;
    final data = event['data'];
    if (data is! Uint8List) return;
    switch (event['type']) {
      case 'app':
        _deliverPacket(data);
      case 'appState':
        _deliverState(data, event['from'] as String? ?? '');
    }
  }

  void _deliverPacket(Uint8List bytes) {
    final String msgId;
    try {
      msgId = WireMeshPacket.decode(bytes).msgIdHex;
    } catch (_) {
      return; // not one of the app's packets
    }
    if (_inboundMsgIds.length >= _maxInboundIds) {
      _inboundMsgIds.remove(_inboundMsgIds.first);
    }
    _inboundMsgIds.add(msgId);
    _packetCtrl.add(InboundPacketEvent(peerId: 'meshv1', rawPacket: bytes));
  }

  /// A state event is a list of `kind (1 B) ‖ length (2 B) ‖ bytes`.
  void _deliverState(Uint8List state, String from) {
    var at = 0;
    while (at + 3 <= state.length) {
      final kind = state[at];
      final length = (state[at + 1] << 8) | state[at + 2];
      at += 3;
      if (at + length > state.length) return; // truncated: drop the rest
      final bytes = Uint8List.sublistView(state, at, at + length);
      at += length;
      if (kind == _kindPacket) {
        _deliverPacket(Uint8List.fromList(bytes));
      } else if (kind == _kindBeacon && length == kBeaconFrameBytes) {
        try {
          _beaconCtrl.add(InboundBeaconEvent(
            peerId: 'meshv1:$from',
            frame: BeaconFrame.decode(Uint8List.fromList(bytes)),
            // The protocol core reports no signal strength; a neutral value.
            rssi: -65,
          ));
        } catch (_) {}
      }
    }
  }

  // ---- outbound -----------------------------------------------------------

  /// With [reportFailure] a packet the core could not store is reported to
  /// the caller, who still holds it, instead of being dropped.
  Future<void> _sendApp(
    Uint8List bytes, {
    required String msgId,
    bool reportFailure = false,
  }) async {
    final node = _node;
    if (node == null) return;
    try {
      final eventId = await node.sendApp(_gid, bytes);
      if (_eventIds.length >= _maxEventIds) _eventIds.remove(_eventIds.keys.first);
      _eventIds[msgId] = eventId;
    } catch (error) {
      debugPrint('CrowdHops: mesh v1 send failed (${error.runtimeType})');
      if (reportFailure) throw const MeshPublishFailed();
    }
  }

  @override
  ({bool saved, int custody})? packetProgress(String msgIdHex) {
    final node = _node;
    final eventId = _eventIds[msgIdHex];
    if (node == null || eventId == null) return null;
    final status = node.status(eventId);
    return (
      saved: status['saved'] == true,
      custody: (status['custody'] as int?) ?? 0,
    );
  }

  @override
  Future<void> updateLocalBeacon(Uint8List beaconFrame18) async {
    if (!_started || _disposed) return;
    BeaconFrame.decode(beaconFrame18); // rejects a malformed frame
    if (_beacon != null && listEquals(_beacon, beaconFrame18)) return;
    _beacon = Uint8List.fromList(beaconFrame18);
    _scheduleState(beaconGap);
  }

  /// With [slot] the packet is this phone's current state (a position): the
  /// mesh keeps only the newest one per phone, at every hop.
  @override
  Future<void> broadcastPacket(Uint8List packetBytes, {String? slot}) async {
    if (!_started || _disposed) return;
    final msgId = WireMeshPacket.decode(packetBytes).msgIdHex;
    if (_inboundMsgIds.contains(msgId)) return;
    final bytes = Uint8List.fromList(packetBytes);

    if (slot != null) {
      _slots[slot] = (bytes: bytes, at: DateTime.now());
      _scheduleState(positionGap);
      return;
    }
    if (_node == null) {
      if (_pending.length >= _maxPending) _pending.removeAt(0);
      _pending.add((bytes: bytes, msgId: msgId));
      return;
    }
    await _sendApp(bytes, msgId: msgId, reportFailure: true);
  }

  /// The protocol has no single-peer delivery; every phone carries the packet
  /// and only the holder of the right key can open it.
  @override
  Future<void> sendPacketToPeer(
    String peerId,
    Uint8List packetBytes, {
    String? slot,
  }) =>
      broadcastPacket(packetBytes, slot: slot);

  /// Sends the state after [wait], or sooner if a send is already due sooner.
  void _scheduleState(Duration wait) {
    if (_disposed || !_started) return;
    final due = DateTime.now().add(wait);
    final current = _stateDue;
    if (current != null && !due.isBefore(current)) return;
    _stateTimer?.cancel();
    _stateDue = due;
    _stateTimer = Timer(wait, () {
      _stateTimer = null;
      _stateDue = null;
      unawaited(_publishState());
    });
  }

  Future<void> _publishState() async {
    final node = _node;
    if (node == null || _disposed) return;
    final now = DateTime.now();
    _slots.removeWhere((_, v) => now.difference(v.at) > slotLife);

    final out = BytesBuilder(copy: false);
    void add(int kind, Uint8List bytes) {
      if (out.length + 3 + bytes.length > _maxStateBytes) return;
      out.add([kind, bytes.length >> 8, bytes.length & 0xFF]);
      out.add(bytes);
    }

    final beacon = _beacon;
    if (beacon != null) add(_kindBeacon, beacon);
    // Newest first, so that a phone with very many friends drops the stalest.
    final fresh = _slots.values.toList()..sort((a, b) => b.at.compareTo(a.at));
    for (final slot in fresh) {
      add(_kindPacket, slot.bytes);
    }
    if (out.isEmpty) return;
    try {
      await node.sendAppState(_gid, out.takeBytes());
    } catch (error) {
      debugPrint('CrowdHops: mesh v1 state send failed (${error.runtimeType})');
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _poll?.cancel();
    _stateTimer?.cancel();
    final links = _links;
    if (links != null) unawaited(links.stop().catchError((_) {}));
    _gnss?.dispose();
    _beaconCtrl.close();
    _packetCtrl.close();
    _peerCountCtrl.close();
  }
}
