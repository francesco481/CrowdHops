// Port Dart al tools/protocol-lab/src/store.js. Jurnal append-only: len u32 | crc32 u32 | tip u8 | payload.
// Coada parțială/coruptă e trunchiată la deschidere. append() revine după flushSync (fsync).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'codec.dart';
import 'crypto.dart' show hex, unhex, cat, u32be;

abstract final class Rec { static const put = 1, del = 2, kv = 3, kvdel = 4; }

final List<int> _crcTable = List<int>.generate(256, (n) {
  var c = n; for (var k = 0; k < 8; k++) { c = (c & 1) != 0 ? 0xedb88320 ^ (c >> 1) : c >> 1; } return c;
});
int crc32(List<int> data) { var c = 0xffffffff; for (final b in data) { c = _crcTable[(c ^ b) & 0xff] ^ (c >> 8); } return (c ^ 0xffffffff) & 0xffffffff; }

Uint8List frameRec(int type, List<int> payload) {
  final body = cat([[type], payload]);
  return cat([u32be(body.length), u32be(crc32(body)), body]);
}
({List<({int type, Uint8List p})> recs, int validLen}) parseRecs(Uint8List buf) {
  final out = <({int type, Uint8List p})>[]; var o = 0; final d = ByteData.sublistView(buf);
  while (o + 8 <= buf.length) {
    final len = d.getUint32(o), crc = d.getUint32(o + 4);
    if (len < 1 || len > (1 << 20) || o + 8 + len > buf.length) break;
    final body = buf.sublist(o + 8, o + 8 + len);
    if (crc32(body) != crc) break;
    out.add((type: body[0], p: body.sublist(1))); o += 8 + len;
  }
  return (recs: out, validLen: o);
}

abstract class Backend {
  List<({int type, Uint8List p})> recovered = [];
  int size = 0;
  void append(Uint8List rec);
  void rewrite(List<Uint8List> recs);
  void close() {}
}

class FileBackend extends Backend {
  final String file; final bool fsync; late RandomAccessFile _raf; int truncated = 0;
  FileBackend(this.file, {this.fsync = true}) {
    final f = File(file); f.parent.createSync(recursive: true);
    final buf = f.existsSync() ? f.readAsBytesSync() : Uint8List(0);
    final r = parseRecs(buf); recovered = r.recs; truncated = buf.length - r.validLen;
    _raf = f.openSync(mode: FileMode.append);
    if (truncated > 0) _raf.truncateSync(r.validLen);
    _raf.setPositionSync(r.validLen); size = r.validLen;
  }
  @override
  void append(Uint8List rec) { _raf.writeFromSync(rec); if (fsync) _raf.flushSync(); size += rec.length; }
  @override
  void rewrite(List<Uint8List> recs) {
    final tmp = File('$file.tmp'); final r = tmp.openSync(mode: FileMode.write);
    for (final x in recs) { r.writeFromSync(x); }
    r.flushSync(); r.closeSync(); _raf.closeSync();
    tmp.renameSync(file);
    _raf = File(file).openSync(mode: FileMode.append); size = recs.fold(0, (a, x) => a + x.length);
  }
  @override
  void close() => _raf.closeSync();
}

class MemBackend extends Backend {
  List<Uint8List> buf = [];
  MemBackend reopen() { recovered = parseRecs(cat(buf)).recs; return this; }
  @override
  void append(Uint8List rec) { buf.add(rec); size += rec.length; }
  @override
  void rewrite(List<Uint8List> recs) { buf = [...recs]; size = recs.fold(0, (a, x) => a + x.length); }
  Uint8List bytes() => cat(buf);
}

class StoredEvent { final Envelope env; final int hops, recvAt; final bool origin;
  StoredEvent(this.env, this.hops, this.origin, this.recvAt); Uint8List get raw => env.raw; }

int prioOf(int type) => switch (type) { EvType.sos || EvType.sosCancel => 5, EvType.keyrot || EvType.roster => 4, EvType.msg || EvType.app => 3, EvType.rcpt => 2, EvType.pos || EvType.presence || EvType.appState => 1, _ => 0 };

class EventStore {
  final Backend be; final int maxBytes; final double groupQuota;
  final events = <String, StoredEvent>{}, slots = <String, String>{}, seen = <String, int>{}, kv = <String, Uint8List>{};
  final byTag = <String, int>{}; int bytes = 0;
  int epoch = 0; int lastChangeS = 0;
  EventStore(this.be, {this.maxBytes = 4 << 20, this.groupQuota = 0.5}) {
    for (final r in be.recovered) { _apply(r.type, r.p); }
    be.recovered = [];
  }
  void _apply(int type, Uint8List p) {
    final d = ByteData.sublistView(p);
    if (type == Rec.put) { _index(decodeEnvelope(p.sublist(6)), p[0], p[1] == 1, d.getUint32(2)); }
    else if (type == Rec.del) { final id = hex(p.sublist(0, 16)); _unindex(id); seen[id] = d.getUint32(17); }
    else if (type == Rec.kv) { final kl = p[0]; kv[utf8.decode(p.sublist(1, 1 + kl))] = p.sublist(1 + kl); }
    else if (type == Rec.kvdel) { kv.remove(utf8.decode(p.sublist(1, 1 + p[0]))); }
  }
  void _index(Envelope env, int hops, bool origin, int recvAt) {
    final id = hex(env.id); events[id] = StoredEvent(env, hops, origin, recvAt);
    if (env.slot != null) slots[hex(env.slot!)] = id;
    bytes += env.raw.length; epoch++; final t = hex(env.gtag); byTag[t] = (byTag[t] ?? 0) + env.raw.length;
  }
  void _unindex(String id) {
    final e = events.remove(id); if (e == null) return;
    bytes -= e.raw.length; epoch++; final t = hex(e.env.gtag); byTag[t] = byTag[t]! - e.raw.length;
    if (e.env.slot != null && slots[hex(e.env.slot!)] == id) slots.remove(hex(e.env.slot!));
  }
  bool has(String id) => events.containsKey(id);
  bool known(String id) => events.containsKey(id) || seen.containsKey(id);
  StoredEvent? get(String id) => events[id];

  // 'stored' | 'dup' | 'stale' | 'expired' | 'no_space'
  String put(Envelope env, {int hops = 0, bool origin = false, required int now, bool isForeign = false}) {
    final id = hex(env.id);
    if (events.containsKey(id) || seen.containsKey(id)) return 'dup';
    if (env.expiresAt < now) return 'expired';
    if (env.slot != null) {
      final cur = slots[hex(env.slot!)];
      if (cur != null) {
        final c = events[cur]!.env;
        if (c.seq >= env.seq) { _del(env.id, 3, env.expiresAt); return 'stale'; }
        _del(c.id, 3, c.expiresAt);
      }
    }
    if (!_makeRoom(env, isForeign, origin, now)) return 'no_space';
    final p = cat([[hops, origin ? 1 : 0], u32be(now), env.raw]);
    be.append(frameRec(Rec.put, p)); _index(env, hops, origin, now);
    // Doar evenimentele intrate în verificarea exactă (non-slot) extind fereastra de cutoff; max(sosire, creare).
    if (env.slot == null) { final c = now > env.created ? now : env.created; if (c > lastChangeS) lastChangeS = c; }
    _maybeCompact();
    return 'stored';
  }
  void _del(Uint8List id, int reason, int expires) {
    be.append(frameRec(Rec.del, cat([id, [reason], u32be(expires)]))); _unindex(hex(id)); seen[hex(id)] = expires;
  }
  void delete(String id, [int reason = 1]) { final e = events[id]; _del(unhex(id), reason, e?.env.expiresAt ?? 0); }
  bool _makeRoom(Envelope env, bool isForeign, bool origin, int now) {
    final need = env.raw.length;
    if (isForeign && (byTag[hex(env.gtag)] ?? 0) + need > maxBytes * groupQuota) return false;
    if (bytes + need <= maxBytes) return true;
    sweep(now);
    final victims = events.values.where((e) => !e.origin).toList()
      ..sort((a, b) { final d = prioOf(a.env.type) - prioOf(b.env.type); return d != 0 ? d : a.recvAt - b.recvAt; });
    for (final v in victims) {
      if (bytes + need <= maxBytes) break;
      if (!origin && prioOf(v.env.type) > prioOf(env.type)) break;
      _del(v.env.id, 5, v.env.expiresAt);
    }
    return bytes + need <= maxBytes;
  }
  void sweep(int now) {
    for (final e in events.values.toList()) { if (e.env.expiresAt < now) _del(e.env.id, 4, e.env.expiresAt); }
    seen.removeWhere((_, exp) => exp < now);
  }
  void setKV(String k, List<int> v) { final kb = utf8.encode(k); be.append(frameRec(Rec.kv, cat([[kb.length], kb, v]))); kv[k] = Uint8List.fromList(v); }
  void delKV(String k) { final kb = utf8.encode(k); be.append(frameRec(Rec.kvdel, cat([[kb.length], kb]))); kv.remove(k); }
  dynamic getJSON(String k) { final v = kv[k]; return v == null ? null : jsonDecode(utf8.decode(v)); }
  void setJSON(String k, Object? o) => setKV(k, utf8.encode(jsonEncode(o)));
  void _maybeCompact() { var live = 0; for (final e in events.values) { live += e.raw.length + 14; } if (be.size >= 2 * live + 256 * 1024) compact(); }
  void compact() {
    final recs = <Uint8List>[
      for (final e in events.values) frameRec(Rec.put, cat([[e.hops, e.origin ? 1 : 0], u32be(e.recvAt), e.raw])),
      for (final s in seen.entries) frameRec(Rec.del, cat([unhex(s.key), [1], u32be(s.value)])),
      for (final k in kv.entries) frameRec(Rec.kv, cat([[utf8.encode(k.key).length], utf8.encode(k.key), k.value])),
    ];
    be.rewrite(recs);
  }
}
