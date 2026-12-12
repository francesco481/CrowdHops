import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../../domain/models.dart';
import '../protocol/wire_codec.dart';
import 'mesh_transport.dart';

/// One synced document: an id, opaque bytes and the writer's clock.
class MeshDoc {
  final String id;
  final Uint8List bytes;
  final int unixSec;

  const MeshDoc({required this.id, required this.bytes, required this.unixSec});
}

/// The two store operations the mesh needs. Ditto implements them on a phone
/// (`DittoDocStore`); tests use an in-memory hub, so the transport's own logic
/// runs without the SDK.
abstract class MeshDocStore {
  /// Writes [doc]. With [replace] an existing document with the same id is
  /// overwritten, otherwise the first writer wins and the call is a no-op.
  Future<void> put(String collection, MeshDoc doc, {required bool replace});

  /// Syncs [collection] with nearby peers and calls [onDocs] with every
  /// document newer than [sinceSec], now and after each change. Returns a
  /// function that stops both.
  void Function() watch(
    String collection,
    int sinceSec,
    void Function(List<MeshDoc> docs) onDocs,
  );
}

/// Where the user's own position comes from.
abstract class GnssSource {
  Stream<GeoDelta4?> get deltas;
  Future<void> start();
  Future<void> stop();
  void dispose();
}

/// Phone GPS through the existing native plugin, without starting its radios.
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

/// Carries beacons and packets as documents in a store that syncs phone to
/// phone (Ditto: Bluetooth LE, local Wi-Fi, AWDL).
///
/// The store does the multi-hop relay and the store-and-forward itself: a
/// phone passes on every document it holds, so this transport never
/// re-broadcasts what it received. Everything written here is already
/// encrypted or signed by the layers above; any phone with the app can read
/// these collections.
class DittoMeshTransport implements MeshTransport {
  DittoMeshTransport({
    required Listenable changes,
    required MeshDocStore? Function() currentStore,
    required int Function() currentPeers,
    GnssSource? gnss,
    DateTime Function()? clock,
    this.beaconInterval = const Duration(seconds: 5),
  })  : _changes = changes,
        _currentStore = currentStore,
        _currentPeers = currentPeers,
        _gnss = gnss,
        _clock = clock ?? DateTime.now;

  static const String beaconCollection = 'ch_beacons';
  static const String packetCollection = 'ch_packets';

  /// Beacons older than this are ignored: the phone has left or is off.
  static const Duration beaconWindow = Duration(minutes: 20);

  /// Packets older than this are not delivered to a phone that just started.
  static const Duration packetWindow = Duration(hours: 12);

  static const int _maxPending = 64;
  static const int _maxInboundIds = 8192;

  /// Shortest time between two beacon writes; the latest beacon always wins.
  final Duration beaconInterval;

  final Listenable _changes;
  final MeshDocStore? Function() _currentStore;
  final int Function() _currentPeers;
  final GnssSource? _gnss;
  final DateTime Function() _clock;

  final _beaconCtrl = StreamController<InboundBeaconEvent>.broadcast();
  final _packetCtrl = StreamController<InboundPacketEvent>.broadcast();
  final _peerCountCtrl = StreamController<int>.broadcast();

  MeshDocStore? _store;
  final List<void Function()> _cancels = [];

  /// Last content seen per document, so that a change is delivered once and
  /// our own writes never come back as inbound.
  final Map<String, int> _seen = {};

  /// Message ids that arrived from the store. The router asks to forward
  /// them; the store already did.
  final Set<String> _inboundMsgIds = {};

  final List<({MeshDoc doc, bool replace})> _pendingPackets = [];
  Uint8List? _latestBeacon;
  Uint8List? _writtenBeacon;
  DateTime? _lastBeaconWrite;
  Timer? _beaconTimer;

  int _peers = 0;
  bool _started = false;
  bool _disposed = false;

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

  /// The store's owner asks for the radio permissions before it opens.
  @override
  Future<bool> requestPermissions() async => true;

  @override
  Future<void> start({required String displayName}) async {
    if (_started || _disposed) return;
    _started = true;
    _changes.addListener(_sync);
    unawaited(_gnss?.start());
    _sync();
  }

  @override
  Future<void> stop() async {
    if (!_started) return;
    _started = false;
    _changes.removeListener(_sync);
    _beaconTimer?.cancel();
    _detach();
    _setPeers(0);
    await _gnss?.stop();
  }

  void _sync() {
    if (!_started || _disposed) return;
    final store = _currentStore();
    if (!identical(store, _store)) {
      _detach();
      _store = store;
      if (store != null) _attach(store);
    }
    _setPeers(store == null ? 0 : _currentPeers());
  }

  void _setPeers(int peers) {
    if (peers == _peers) return;
    _peers = peers;
    if (!_peerCountCtrl.isClosed) _peerCountCtrl.add(peers);
  }

  void _attach(MeshDocStore store) {
    final now = _nowSec();
    _cancels.add(store.watch(
      beaconCollection,
      now - beaconWindow.inSeconds,
      _onBeaconDocs,
    ));
    _cancels.add(store.watch(
      packetCollection,
      now - packetWindow.inSeconds,
      _onPacketDocs,
    ));
    // Location permission is granted by now on Android; ask the GPS again.
    unawaited(_gnss?.start());

    _writtenBeacon = null;
    _lastBeaconWrite = null;
    if (_latestBeacon != null) _writeBeaconNow();
    final pending = List.of(_pendingPackets);
    _pendingPackets.clear();
    for (final p in pending) {
      unawaited(_put(store, packetCollection, p.doc, replace: p.replace));
    }
  }

  void _detach() {
    for (final cancel in _cancels) {
      try {
        cancel();
      } catch (_) {}
    }
    _cancels.clear();
    _store = null;
  }

  int _nowSec() => _clock().millisecondsSinceEpoch ~/ 1000;

  /// True the first time this content is seen under [key].
  bool _isNew(String key, Uint8List bytes) {
    final hash = Object.hashAll(bytes);
    if (_seen[key] == hash) return false;
    _seen[key] = hash;
    return true;
  }

  void _onBeaconDocs(List<MeshDoc> docs) {
    if (_disposed) return;
    for (final doc in docs) {
      if (doc.bytes.length != kBeaconFrameBytes) continue;
      if (!_isNew('b/${doc.id}', doc.bytes)) continue;
      try {
        _beaconCtrl.add(InboundBeaconEvent(
          peerId: 'ditto:${doc.id}',
          frame: BeaconFrame.decode(doc.bytes),
          // The store reports no signal strength; this is a neutral value.
          rssi: -65,
        ));
      } catch (_) {}
    }
  }

  void _onPacketDocs(List<MeshDoc> docs) {
    if (_disposed) return;
    for (final doc in docs) {
      if (!_isNew('p/${doc.id}', doc.bytes)) continue;
      try {
        // Positions arrive several times a second; remember the recent ones.
        if (_inboundMsgIds.length >= _maxInboundIds) {
          _inboundMsgIds.remove(_inboundMsgIds.first);
        }
        _inboundMsgIds.add(WireMeshPacket.decode(doc.bytes).msgIdHex);
      } catch (_) {
        continue;
      }
      _packetCtrl.add(InboundPacketEvent(peerId: 'ditto', rawPacket: doc.bytes));
    }
  }

  Future<void> _put(
    MeshDocStore store,
    String collection,
    MeshDoc doc, {
    required bool replace,
  }) async {
    try {
      await store.put(collection, doc, replace: replace);
    } catch (error) {
      debugPrint('CrowdHops: mesh store write failed (${error.runtimeType})');
    }
  }

  @override
  Future<void> updateLocalBeacon(Uint8List beaconFrame18) async {
    if (!_started || _disposed) return;
    BeaconFrame.decode(beaconFrame18); // rejects a malformed frame
    _latestBeacon = Uint8List.fromList(beaconFrame18);

    final last = _lastBeaconWrite;
    final wait = last == null
        ? Duration.zero
        : beaconInterval - _clock().difference(last);
    if (wait <= Duration.zero) {
      _writeBeaconNow();
    } else {
      _beaconTimer ??= Timer(wait, () {
        _beaconTimer = null;
        _writeBeaconNow();
      });
    }
  }

  void _writeBeaconNow() {
    final store = _store;
    final bytes = _latestBeacon;
    if (store == null || bytes == null || _disposed) return;
    if (_writtenBeacon != null && listEquals(_writtenBeacon, bytes)) return;
    _writtenBeacon = bytes;
    _lastBeaconWrite = _clock();
    // The id rotates with the beacon's own 15-minute id, so the document
    // cannot be followed for longer than the beacon itself.
    final id = BeaconFrame.decode(bytes).ephemeralIdHex;
    _isNew('b/$id', bytes);
    unawaited(_put(
      store,
      beaconCollection,
      MeshDoc(id: id, bytes: bytes, unixSec: _nowSec()),
      replace: true,
    ));
  }

  /// With [slot] the packet replaces the previous one written under the same
  /// slot, for state that only matters in its latest version (a position).
  @override
  Future<void> broadcastPacket(Uint8List packetBytes, {String? slot}) async {
    if (!_started || _disposed) return;
    final msgId = WireMeshPacket.decode(packetBytes).msgIdHex;
    if (_inboundMsgIds.contains(msgId)) return;

    final bytes = Uint8List.fromList(packetBytes);
    final doc = MeshDoc(id: slot ?? msgId, bytes: bytes, unixSec: _nowSec());
    final replace = slot != null;
    _isNew('p/${doc.id}', bytes);

    final store = _store;
    if (store == null) {
      if (_pendingPackets.length >= _maxPending) _pendingPackets.removeAt(0);
      _pendingPackets.add((doc: doc, replace: replace));
      return;
    }
    await _put(store, packetCollection, doc, replace: replace);
  }

  /// The store has no single-peer delivery; every phone gets the document and
  /// only the holder of the right key can open it.
  @override
  Future<void> sendPacketToPeer(
    String peerId,
    Uint8List packetBytes, {
    String? slot,
  }) =>
      broadcastPacket(packetBytes, slot: slot);

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _changes.removeListener(_sync);
    _beaconTimer?.cancel();
    _detach();
    _gnss?.dispose();
    _beaconCtrl.close();
    _packetCtrl.close();
    _peerCountCtrl.close();
  }
}
