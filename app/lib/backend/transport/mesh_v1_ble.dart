// BLE links for the mesh v1 protocol core, over the native MeshBle modules
// (ios/Runner/AppDelegate.swift, android MeshV1Ble.kt). Flow control: a new batch goes out only after the native side reports
// the previous one drained. Double connections (A central→B and B central→A)
// are reduced to one after HELLO: the link started by the smaller eph stays.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:mesh_core/mesh_core.dart';

import 'mesh_v1_transport.dart';

class _BleLink {
  _BleLink(this.id, this.role, this.mtu);

  final String id, role;
  final int mtu;
  bool busy = false;
  DateTime busySince = DateTime.now();
  final DateTime since = DateTime.now();

  /// When this phone last received anything on the link.
  DateTime lastRx = DateTime.now();
}

class MeshV1BleLinks extends MeshV1Links {
  MeshV1BleLinks(
    this.node, {
    this.batchFrames = 8,
    this.maxLinks = 6,
    this.quietLimit = const Duration(seconds: 25),
  });

  /// A link on which nothing arrived for this long is closed, so the two
  /// phones can connect again. Every live link carries a HELLO at least each
  /// `helloEveryS` (5 s on phones, 15 s on older builds), so silence this
  /// long means the other end is gone even if the radio link looks up.
  final Duration quietLimit;

  static const _method = MethodChannel('mesh/ble');
  static const _events = EventChannel('mesh/ble/events');

  final MeshNode node;
  final int batchFrames;
  final int maxLinks;
  final _links = <String, _BleLink>{};

  /// `on`, `off`, `unauthorized`, `unsupported` or `unknown`, from the phone.
  String state = 'unknown';

  @override
  String get radioState => state;

  StreamSubscription<dynamic>? _sub;
  Timer? _pump, _tick;

  @override
  Future<void> start() async {
    _sub ??= _events
        .receiveBroadcastStream()
        .listen(_onEvent, onError: (Object _) {});
    await _method.invokeMethod('start', {'maxLinks': maxLinks});
    _pump = Timer.periodic(const Duration(milliseconds: 40), (_) => _pumpAll());
    _tick = Timer.periodic(const Duration(seconds: 1), (_) async {
      await node.tick();
      _dedupe();
    });
  }

  @override
  Future<void> stop() async {
    _pump?.cancel();
    _tick?.cancel();
    _pump = null;
    _tick = null;
    await _method.invokeMethod('stop');
    for (final id in _links.keys.toList()) {
      _down(id);
    }
    await _sub?.cancel();
    _sub = null;
  }

  /// Phones connected directly, by the temporary id in their HELLO, not links.
  @override
  int get uniquePeers => {
        for (final id in _links.keys)
          if (node.sessions[id]?.hello != null) hex(node.sessions[id]!.hello!['eph']),
      }.length;

  void _onEvent(dynamic raw) {
    final m = Map<String, dynamic>.from(raw as Map);
    switch (m['e']) {
      case 'state':
        state = m['v'] as String? ?? 'unknown';
      case 'up':
        final link = _BleLink(
          m['link'] as String,
          m['role'] as String,
          (m['mtu'] as num).toInt(),
        );
        _links[link.id] = link;
        node.linkUp(link.id, mtu: link.mtu);
        _pump1(link);
      case 'rx':
        final link = _links[m['link']];
        if (link != null) {
          link.lastRx = DateTime.now();
          node.receive(link.id, m['data'] as Uint8List);
        }
      case 'drained':
        final link = _links[m['link']];
        if (link != null) {
          link.busy = false;
          _pump1(link);
        }
      case 'down':
        _down(m['link'] as String);
    }
  }

  void _down(String id) {
    if (_links.remove(id) == null) return;
    node.linkDown(id);
  }

  void _pumpAll() {
    for (final link in _links.values) {
      _pump1(link);
    }
  }

  void _pump1(_BleLink link) {
    // Safety net: if the native side does not confirm in 300 ms, go on; the
    // protocol resends what is missing.
    if (link.busy &&
        DateTime.now().difference(link.busySince).inMilliseconds < 300) {
      return;
    }
    final frames = node.pull(link.id, link.mtu * batchFrames);
    if (frames.isEmpty) return;
    link.busy = true;
    link.busySince = DateTime.now();
    _method.invokeMethod('send', {'link': link.id, 'frames': frames}).then((ok) {
      if (ok != true) link.busy = false;
    });
  }

  final _heldEph = <String>{};

  void _dedupe() {
    final now = DateTime.now();
    for (final link in _links.values.toList()) {
      if (now.difference(link.lastRx) > quietLimit) {
        _method.invokeMethod('disconnect', {'link': link.id});
        _down(link.id);
      }
    }
    for (final link in _links.values.toList()) {
      if (link.role == 'central' &&
          node.sessions[link.id]?.hello == null &&
          DateTime.now().difference(link.since).inSeconds > 8) {
        _method.invokeMethod('disconnect', {'link': link.id});
        _down(link.id);
      }
    }
    final byEph = <String, List<String>>{};
    for (final id in _links.keys) {
      final hello = node.sessions[id]?.hello;
      if (hello != null) (byEph[hex(hello['eph'])] ??= []).add(id);
    }
    final mine = hex(node.eph);
    byEph.forEach((peerEph, ids) {
      if (ids.length < 2) return;
      final keepRole = mine.compareTo(peerEph) < 0 ? 'central' : 'peripheral';
      for (final id in ids) {
        final link = _links[id]!;
        // Only the central can close a BLE connection on iOS.
        if (link.role != keepRole && link.role == 'central') {
          _heldEph.add(peerEph);
          _method.invokeMethod('disconnect', {'link': id, 'holdSec': 600.0});
          _down(id);
        }
      }
    });
    // The kept link went down: allow connecting again.
    for (final eph in [..._heldEph]) {
      if (!byEph.containsKey(eph)) {
        _heldEph.remove(eph);
        _method.invokeMethod('unhold');
      }
    }
  }
}
