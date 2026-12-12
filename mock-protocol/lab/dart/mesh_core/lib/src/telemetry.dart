// Jurnal local §9 (contract comun telefon–Mac): JSONL UTF-8, un obiect pe linie terminată cu LF.
// Primele 7 câmpuri sunt obligatorii și în ordine: v, session, node, boot, seq, mono_us, event.
// Persistent, incremental, segmentat, limitat (retenție) cu contor de pierderi; o linie parțială după crash e ignorată.
// Nu scrie text de mesaj, chei, adrese radio, seriale sau identificatori permanenți (listă albă de câmpuri).
import 'dart:convert';
import 'dart:io';
import 'crypto.dart' show randomBytes, hex;

const kTelemetryEvents = {
  'start', 'stop', 'discover', 'link_up', 'link_down', 'create', 'tx', 'rx', 'store', 'forward', 'display', 'ack',
  'duplicate', 'expire', 'retry', 'role', 'sample', 'clock', 'lifecycle',
};
const _allowed = {
  'transport', 'peer', 'msg', 'bytes', 'rssi_dbm', 'queue', 'role', 'cluster', 'battery_pct', 'cpu_pct', 'ram_bytes', 'state',
  'ack_kind', 'traffic', 'offset_us', 'rtt_us', 'uncertainty_us', 'drift_ppm', 'kind', 'mine', 'peer_eph', 'eph', 'lost',
  'app_version', 'protocol_version', 'mode', 'config', 'reason', 'latency_us', 'mtu', 'link_role',
};

class TelemetryLog {
  final Directory dir; final String session, node, boot; final int maxBytes, segmentBytes;
  final _sw = Stopwatch()..start(); int _seq = 0; RandomAccessFile? _sink; File? _cur; int _curBytes = 0; int lost = 0; int written = 0;
  String transport;
  TelemetryLog(this.dir, {required this.session, required this.node, this.transport = 'ble', this.maxBytes = 20 << 20, this.segmentBytes = 1 << 20, String? boot})
      : boot = boot ?? hex(randomBytes(4)) {
    dir.createSync(recursive: true);
    final lf = File('${dir.path}/lost.txt'); if (lf.existsSync()) lost = int.tryParse(lf.readAsStringSync().trim()) ?? 0;
  }
  static String newSession() => hex(randomBytes(6));

  void log(String event, [Map<String, Object?> f = const {}]) {
    if (!kTelemetryEvents.contains(event)) return;
    final o = <String, Object?>{'v': 1, 'session': session, 'node': node, 'boot': boot, 'seq': ++_seq, 'mono_us': _sw.elapsedMicroseconds, 'event': event};
    if (!f.containsKey('transport') && event != 'start' && event != 'stop') o['transport'] = transport;
    f.forEach((k, v) { if (v != null && _allowed.contains(k)) o[k] = v; });
    final line = '${jsonEncode(o)}\n';
    _roll(line.length);
    final b = utf8.encode(line); _sink!.writeFromSync(b); _curBytes += b.length; written++;
  }
  void _roll(int need) {
    if (_sink != null && _curBytes + need <= segmentBytes) return;
    _sink?.closeSync();
    _cur = File('${dir.path}/seg-${DateTime.now().microsecondsSinceEpoch}-$boot-$_seq.jsonl');
    _sink = _cur!.openSync(mode: FileMode.append); _curBytes = 0;
    _enforceRetention();
  }
  List<File> segments() => (dir.listSync().whereType<File>().where((f) => f.path.endsWith('.jsonl') && f.path.contains('/seg-')).toList())
    ..sort((a, b) => a.path.compareTo(b.path));
  void _enforceRetention() {
    var segs = segments(); var total = segs.fold<int>(0, (a, f) => a + f.lengthSync());
    while (total > maxBytes && segs.length > 1) {
      final victim = segs.first; final lines = victim.readAsLinesSync().length; total -= victim.lengthSync(); victim.deleteSync(); segs = segs.sublist(1);
      lost += lines; File('${dir.path}/lost.txt').writeAsStringSync('$lost');
    }
  }
  Future<void> flush() async { _sink?.flushSync(); }
  /// Export: concatenează segmentele valide într-un singur .jsonl, ignorând liniile parțiale. Nu șterge nimic.
  Future<File> export(String path) async {
    await flush();
    final out = File(path).openWrite();
    for (final s in segments()) {
      for (final l in await s.readAsLines()) {
        if (l.isEmpty) continue;
        try { final o = jsonDecode(l); if (o is Map && o['v'] == 1) { out.write('$l\n'); } } catch (_) {/* linie parțială după crash */}
      }
    }
    await out.flush(); await out.close();
    return File(path);
  }
  Future<void> close() async { _sink?.flushSync(); _sink?.closeSync(); _sink = null; }
}
