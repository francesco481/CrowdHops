// Port Dart al tools/protocol-lab/src/codec.js. Format binar v1, big-endian. Specificația: docs/protocol/mesh-v1.md §3.
import 'dart:typed_data';

const int kVersion = 1;

abstract final class EvType {
  static const msg = 1, pos = 2, sos = 3, sosCancel = 4, rcpt = 5, keyrot = 6, roster = 7, presence = 8;
  /// Extensie CrowdHops (nu există în referința Node): pachete opace ale aplicației, deja criptate de ea.
  /// `app` = pachet imuabil (mesaj, SOS, cerere de prietenie); `appState` = stare înlocuibilă (poziții, beacon),
  /// un singur slot per membru, seq-ul cel mai mare câștigă la fiecare hop.
  static const app = 9, appState = 10;
  static const all = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10];
  static bool isReplaceable(int type) => type == pos || type == presence || type == appState;
}

abstract final class FrType {
  static const hello = 0x01, summary = 0x02, req = 0x03, data = 0x04, ack = 0x05,
      cancel = 0x06, idsreq = 0x07, ids = 0x08, inv = 0x09, seg = 0x0f;
}

abstract final class CancelReason {
  static const have = 1, declined = 2, superseded = 3, expired = 4, noSpace = 5;
}

abstract final class Limits {
  static const maxCt = 1984, frag = 128, maxFrags = 16, minMtu = 64, maxMtu = 4096;
  static const maxTtlMin = 7 * 24 * 60, maxBloom = 8192, maxTags = 32, maxList = 255, buckets = 16;
}

const int kReplaceable = 0x01;

class CodecError implements Exception {
  final String msg;
  CodecError(this.msg);
  @override
  String toString() => 'CodecError: $msg';
}

void _need(bool c, String m) {
  if (!c) throw CodecError(m);
}

class W {
  final _b = BytesBuilder(copy: false);
  W u8(int v) { _b.addByte(v & 0xff); return this; }
  W u16(int v) { _b.add([(v >> 8) & 0xff, v & 0xff]); return this; }
  W u32(int v) { _b.add([(v >> 24) & 0xff, (v >> 16) & 0xff, (v >> 8) & 0xff, v & 0xff]); return this; }
  W bytes(List<int> b, [int? n]) { if (n != null) _need(b.length == n, 'lungime ${b.length}≠$n'); _b.add(b); return this; }
  Uint8List done() => _b.toBytes();
}

class R {
  final Uint8List b;
  int o = 0;
  R(this.b);
  int get left => b.length - o;
  Uint8List take(int n) { _need(left >= n, 'cadru trunchiat'); final s = Uint8List.sublistView(b, o, o + n); o += n; return s; }
  int u8() => take(1)[0];
  int u16() { final s = take(2); return (s[0] << 8) | s[1]; }
  int u32() { final s = take(4); return ((s[0] << 24) | (s[1] << 16) | (s[2] << 8) | s[3]) & 0xffffffff; }
  Uint8List bytes(int n) => Uint8List.fromList(take(n));
  void end() => _need(left == 0, '$left octeți în plus');
}

class Envelope {
  final int type, flags, created, ttlMin, seq;
  final Uint8List id, gtag, ct, header, raw;
  final Uint8List? slot;
  Envelope({required this.type, required this.flags, required this.id, required this.gtag, required this.created,
      required this.ttlMin, this.slot, this.seq = 0, required this.ct, required this.header, required this.raw});
  int get expiresAt => created + ttlMin * 60;
}

Uint8List encodeEnvelopeHeader({required int type, required int flags, required List<int> id, required List<int> gtag,
    required int created, required int ttlMin, List<int>? slot, int seq = 0, required int ctLen}) {
  _need(EvType.all.contains(type), 'tip necunoscut');
  _need(ttlMin >= 1 && ttlMin <= Limits.maxTtlMin, 'ttl invalid');
  _need(ctLen >= 16 && ctLen <= Limits.maxCt, 'ctLen invalid');
  final w = W().u8(kVersion).u8(type).u8(flags).bytes(id, 16).bytes(gtag, 8).u32(created).u16(ttlMin);
  if (flags & kReplaceable != 0) w.bytes(slot!, 8).u32(seq);
  return w.u16(ctLen).done();
}

Envelope decodeEnvelope(Uint8List buf) {
  final r = R(buf);
  final ver = r.u8(); _need(ver == kVersion, 'versiune $ver');
  final type = r.u8(); _need(EvType.all.contains(type), 'tip $type');
  final flags = r.u8(); _need(flags & ~kReplaceable == 0, 'flag rezervat setat');
  final id = r.bytes(16), gtag = r.bytes(8), created = r.u32(), ttlMin = r.u16();
  _need(ttlMin >= 1 && ttlMin <= Limits.maxTtlMin, 'ttl invalid');
  Uint8List? slot; var seq = 0;
  if (flags & kReplaceable != 0) { slot = r.bytes(8); seq = r.u32(); }
  _need(!EvType.isReplaceable(type) || slot != null, 'eveniment înlocuibil fără slot');
  final ctLen = r.u16(); _need(ctLen >= 16 && ctLen <= Limits.maxCt, 'ctLen invalid');
  final headerLen = r.o;
  final ct = r.bytes(ctLen); r.end();
  return Envelope(type: type, flags: flags, id: id, gtag: gtag, created: created, ttlMin: ttlMin, slot: slot, seq: seq,
      ct: ct, header: Uint8List.fromList(buf.sublist(0, headerLen)), raw: Uint8List.fromList(buf));
}

// ---------- Cadre: reprezentare generică prin Map, ca în JS ----------
typedef Frame = Map<String, dynamic>;

W _hdr(int t) => W().u8(kVersion).u8(t);
W _idList(W w, List<Uint8List> ids) { _need(ids.length <= Limits.maxList, 'listă prea lungă'); w.u8(ids.length); for (final i in ids) w.bytes(i, 16); return w; }
List<Uint8List> _readIds(R r) { final n = r.u8(); return [for (var i = 0; i < n; i++) r.bytes(16)]; }

Uint8List encodeFrame(Frame f) {
  final t = f['t'] as int;
  switch (t) {
    case FrType.hello:
      return _hdr(t).u8(f['verMin']).u8(f['verMax']).u16(f['caps']).bytes(f['eph'], 8).u16(f['mtu']).u16(f['kbps'])
          .u8(f['battery']).u8(f['storeFree']).u8(f['load']).u8(f['contacts']).u16(f['stableS']).u8(f['role']).done();
    case FrType.summary:
      final w = _hdr(t).u8(f['flags']);
      final tags = (f['tags'] as List).cast<Uint8List>();
      _need(tags.length <= Limits.maxTags, 'prea multe taguri');
      w.u8(tags.length); for (final g in tags) w.bytes(g, 8);
      w.u32(f['held']); if ((f['flags'] as int) & 4 != 0) w.u32(f['cutoff']);
      final bloom = f['bloom'] as Uint8List;
      w.u8(f['k']).u16(bloom.length).bytes(bloom);
      final buckets = (f['buckets'] as List).cast<Map>();
      _need(buckets.isEmpty || buckets.length == Limits.buckets, 'număr de bucket-uri');
      w.u8(buckets.length); for (final b in buckets) w.u16(b['count']).bytes(b['fp'], 8);
      return w.done();
    case FrType.req:
      final items = (f['items'] as List).cast<Map>(); _need(items.length <= Limits.maxList, 'listă');
      final w = _hdr(t).u8(items.length); for (final it in items) w.bytes(it['id'], 16).u16(it['have']);
      return w.done();
    case FrType.data:
      return _hdr(t).bytes(f['id'], 16).u8(f['idx']).u8(f['cnt']).u8(f['hops']).u16(f['total']).bytes(f['chunk']).done();
    case FrType.ack:
      return _idList(_hdr(t).u8(f['kind']), (f['ids'] as List).cast<Uint8List>()).done();
    case FrType.cancel:
      return _idList(_hdr(t).u8(f['reason']), (f['ids'] as List).cast<Uint8List>()).done();
    case FrType.idsreq:
      return _hdr(t).u16(f['mask']).done();
    case FrType.ids:
      return _idList(_hdr(t).u8(f['bucket']).u8(f['last'] == true ? 1 : 0), (f['ids'] as List).cast<Uint8List>()).done();
    case FrType.inv:
      final items = (f['items'] as List).cast<Map>(); _need(items.length <= Limits.maxList, 'listă');
      final w = _hdr(t).u8(items.length); for (final it in items) w.bytes(it['id'], 16).bytes(it['gtag'], 8).u8(it['type']);
      return w.done();
    case FrType.seg:
      return _hdr(t).u16(f['seq']).u8(f['idx']).u8(f['cnt']).bytes(f['bytes']).done();
  }
  throw CodecError('cadru necunoscut $t');
}

Frame decodeFrame(Uint8List buf) {
  final r = R(buf);
  final ver = r.u8(); _need(ver == kVersion, 'versiune $ver');
  final t = r.u8(); late Frame f;
  switch (t) {
    case FrType.hello:
      f = {'t': t, 'verMin': r.u8(), 'verMax': r.u8(), 'caps': r.u16(), 'eph': r.bytes(8), 'mtu': r.u16(), 'kbps': r.u16(),
        'battery': r.u8(), 'storeFree': r.u8(), 'load': r.u8(), 'contacts': r.u8(), 'stableS': r.u16(), 'role': r.u8()};
      _need(f['verMin'] <= f['verMax'], 'interval versiuni');
      _need(f['mtu'] >= Limits.minMtu && f['mtu'] <= Limits.maxMtu, 'mtu');
      _need(f['battery'] <= 100 || f['battery'] == 255, 'baterie');
      _need(f['role'] <= 2, 'rol');
    case FrType.summary:
      final flags = r.u8(); final nt = r.u8(); _need(nt <= Limits.maxTags, 'taguri');
      final tags = [for (var i = 0; i < nt; i++) r.bytes(8)];
      final held = r.u32(); final cutoff = flags & 4 != 0 ? r.u32() : null; final k = r.u8(); _need(k <= 16, 'k');
      final bl = r.u16(); _need(bl <= Limits.maxBloom, 'bloom');
      final bloom = r.bytes(bl); final nb = r.u8(); _need(nb == 0 || nb == Limits.buckets, 'bucket-uri');
      final buckets = [for (var i = 0; i < nb; i++) {'count': r.u16(), 'fp': r.bytes(8)}];
      f = {'t': t, 'flags': flags, 'tags': tags, 'held': held, 'k': k, 'bloom': bloom, 'buckets': buckets};
      if (cutoff != null) f['cutoff'] = cutoff;
    case FrType.req:
      final n = r.u8();
      f = {'t': t, 'items': [for (var i = 0; i < n; i++) {'id': r.bytes(16), 'have': r.u16()}]};
    case FrType.data:
      final id = r.bytes(16), idx = r.u8(), cnt = r.u8(), hops = r.u8(), total = r.u16();
      _need(cnt >= 1 && cnt <= Limits.maxFrags && idx < cnt, 'fragment');
      _need(total <= Limits.maxCt + 64, 'total');
      final chunk = r.bytes(r.left);
      _need(cnt == (total + Limits.frag - 1) ~/ Limits.frag, 'cnt incoerent cu total');
      _need(chunk.length == (idx < cnt - 1 ? Limits.frag : total - (cnt - 1) * Limits.frag), 'lungime fragment');
      f = {'t': t, 'id': id, 'idx': idx, 'cnt': cnt, 'hops': hops, 'total': total, 'chunk': chunk};
    case FrType.ack:
      f = {'t': t, 'kind': r.u8(), 'ids': _readIds(r)};
    case FrType.cancel:
      f = {'t': t, 'reason': r.u8(), 'ids': _readIds(r)};
      _need(f['reason'] >= 1 && f['reason'] <= 5, 'motiv');
    case FrType.idsreq:
      f = {'t': t, 'mask': r.u16()};
    case FrType.ids:
      final bucket = r.u8(); _need(bucket < Limits.buckets, 'bucket');
      f = {'t': t, 'bucket': bucket, 'last': r.u8() == 1, 'ids': _readIds(r)};
    case FrType.inv:
      final n = r.u8();
      f = {'t': t, 'items': [for (var i = 0; i < n; i++) {'id': r.bytes(16), 'gtag': r.bytes(8), 'type': r.u8()}]};
    case FrType.seg:
      f = {'t': t, 'seq': r.u16(), 'idx': r.u8(), 'cnt': r.u8(), 'bytes': r.bytes(r.left)};
      _need(f['cnt'] >= 1 && f['cnt'] <= 64 && f['idx'] < f['cnt'] && (f['bytes'] as Uint8List).isNotEmpty, 'segment');
    default:
      throw CodecError('cadru necunoscut $t');
  }
  r.end();
  return f;
}

const int kDataOverhead = 2 + 16 + 1 + 1 + 1 + 2;
const int kSegOverhead = 2 + 2 + 1 + 1;

int fragmentCount(int envLen) => (envLen + Limits.frag - 1) ~/ Limits.frag;

List<Frame> fragment(Uint8List id, Uint8List env, int hops, [int skipMask = 0]) {
  final cnt = fragmentCount(env.length);
  _need(cnt <= Limits.maxFrags, 'necesită $cnt fragmente > ${Limits.maxFrags}');
  return [
    for (var i = 0; i < cnt; i++)
      if (skipMask & (1 << i) == 0)
        {'t': FrType.data, 'id': id, 'idx': i, 'cnt': cnt, 'hops': hops, 'total': env.length,
          'chunk': Uint8List.sublistView(env, i * Limits.frag, (i + 1) * Limits.frag > env.length ? env.length : (i + 1) * Limits.frag)}
  ];
}
