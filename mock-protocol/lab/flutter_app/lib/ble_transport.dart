// Transport BLE (Dart) peste modulele native MeshBle.swift / MeshBle.kt. Aceeași interfață ca TCP și simulatorul:
// linkUp(mtu negociat) · receive · pull(buget) · linkDown. Control de flux: trimitem un lot nou doar după „drained”.
// Conexiuni duble (A central→F și F central→A): după HELLO păstrăm una deterministic (centralul = eph mai mic).
import 'dart:async';
import 'package:flutter/services.dart';
import 'package:mesh_core/mesh_core.dart';

class BleLink { final String id, role; final int mtu; bool busy = false; DateTime busySince = DateTime.now(); int? rssi; int txFrames = 0, rxFrames = 0; final DateTime since = DateTime.now();
  BleLink(this.id, this.role, this.mtu); }

class BleTransport {
  static const _m = MethodChannel('mesh/ble');
  static const _e = EventChannel('mesh/ble/events');
  final MeshNode node; final TelemetryLog? log;
  final links = <String, BleLink>{};
  String state = 'unknown'; int discovered = 0, retries = 0, dupLinksClosed = 0; String? lastError;
  StreamSubscription? _sub; Timer? _pump, _tick;
  final int batchFrames;
  void Function()? onLinkUp;
  BleTransport(this.node, {this.log, this.batchFrames = 8});

  Future<void> start({int maxLinks = 6}) async {
    _sub ??= _e.receiveBroadcastStream().listen(_onEvent, onError: (e) => lastError = '$e');
    await _m.invokeMethod('start', {'maxLinks': maxLinks});
    _pump = Timer.periodic(const Duration(milliseconds: 40), (_) => _pumpAll());
    _tick = Timer.periodic(const Duration(seconds: 1), (_) async { await node.tick(); _dedupe(); });
    log?.log('lifecycle', {'state': 'mesh_start'});
  }
  Future<void> stop() async {
    _pump?.cancel(); _tick?.cancel(); _pump = null; _tick = null;
    await _m.invokeMethod('stop');
    for (final l in links.keys.toList()) { _down(l, 'stop'); }
    log?.log('lifecycle', {'state': 'mesh_stop'});
  }
  bool get running => _pump != null;
  /// Telefoane unice conectate direct (după ID-ul efemer din HELLO), nu legături.
  int get uniquePeers => {for (final id in links.keys) if (node.sessions[id]?.hello != null) hex(node.sessions[id]!.hello!['eph'])}.length;

  void _onEvent(dynamic ev) {
    final m = Map<String, dynamic>.from(ev as Map);
    switch (m['e']) {
      case 'state': state = m['v']; log?.log('lifecycle', {'state': 'ble_${m['v']}'});
      case 'discover': discovered++; log?.log('discover', {'rssi_dbm': m['rssi']});
      case 'up':
        final l = BleLink(m['link'], m['role'], (m['mtu'] as num).toInt()); links[l.id] = l;
        node.linkUp(l.id, mtu: l.mtu);
        log?.log('link_up', {'peer': l.id, 'mtu': l.mtu, 'link_role': l.role});
        _pump1(l); onLinkUp?.call();
      case 'rx': final l = links[m['link']]; if (l != null) { l.rxFrames++; node.receive(l.id, m['data'] as Uint8List); }
      case 'drained': final l = links[m['link']]; if (l != null) { l.busy = false; _pump1(l); }
      case 'down': _down(m['link'], m['reason']);
      case 'rssi': links[m['link']]?.rssi = m['rssi']; log?.log('sample', {'peer': m['link'], 'rssi_dbm': m['rssi']});
      case 'retry': retries++; log?.log('retry', {});
      case 'err': lastError = m['msg'];
    }
  }
  void _down(String id, String? why) {
    if (links.remove(id) == null) return;
    node.linkDown(id); log?.log('link_down', {'peer': id, 'reason': why});
  }
  void _pumpAll() { for (final l in links.values) { _pump1(l); } }
  void _pump1(BleLink l) {
    // plasă de siguranță: dacă stratul nativ nu confirmă golirea cozii în 300 ms, continuăm (protocolul retrimite ce lipsește)
    if (l.busy && DateTime.now().difference(l.busySince).inMilliseconds < 300) return;
    final frames = node.pull(l.id, l.mtu * batchFrames);
    if (frames.isEmpty) return;
    l.busy = true; l.busySince = DateTime.now(); l.txFrames += frames.length;
    _m.invokeMethod('send', {'link': l.id, 'frames': frames}).then((ok) { if (ok != true) l.busy = false; });
  }
  // Două legături spre același peer (același eph din HELLO). Regula, identică pe ambele telefoane: se păstrează legătura
  // inițiată de telefonul cu eph mai mic. Cealaltă o închide DOAR centralul ei (singurul care poate închide o conexiune
  // BLE pe iOS); perifericul doar așteaptă. Centralul nu se mai reconectează la acel telefon cât timp legătura bună trăiește.
  final _dupEph = <String>{};
  void _dedupe() {
    for (final l in links.values.toList()) {
      if (l.role == 'central' && node.sessions[l.id]?.hello == null && DateTime.now().difference(l.since).inSeconds > 8) {
        _m.invokeMethod('disconnect', {'link': l.id}); _down(l.id, 'no_hello');
      }
    }
    final byEph = <String, List<String>>{};
    for (final id in links.keys) { final h = node.sessions[id]?.hello; if (h != null) (byEph[hex(h['eph'])] ??= []).add(id); }
    final mine = hex(node.eph);
    byEph.forEach((peerEph, ids) {
      if (ids.length < 2) return;
      final keepRole = mine.compareTo(peerEph) < 0 ? 'central' : 'peripheral';
      for (final id in ids) {
        final l = links[id]!;
        if (l.role != keepRole && l.role == 'central') {
          dupLinksClosed++; _dupEph.add(peerEph);
          _m.invokeMethod('disconnect', {'link': id, 'holdSec': 600.0}); _down(id, 'duplicate');
        }
      }
    });
    // legătura păstrată a căzut ⇒ permitem din nou conectarea
    for (final e in [..._dupEph]) {
      if (!byEph.containsKey(e)) { _dupEph.remove(e); _m.invokeMethod('unhold'); }
    }
  }
}
