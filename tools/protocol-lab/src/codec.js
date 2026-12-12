// Codec binar v1. Toți întregii sunt big-endian. Specificația este în docs/protocol/mesh-v1.md §3.
// Plicul (Envelope) este imuabil și autentificat: antetul servește drept AAD pentru AES-GCM.
// Cadrele (Frame) sunt starea de legătură hop-cu-hop și nu se autentifică end-to-end.

export const VERSION = 1;

export const EvType = Object.freeze({ MSG: 1, POS: 2, SOS: 3, SOS_CANCEL: 4, RCPT: 5, KEYROT: 6, ROSTER: 7, PRESENCE: 8 });
export const EvFlag = Object.freeze({ REPLACEABLE: 0x01 });
export const FrType = Object.freeze({
  HELLO: 0x01, SUMMARY: 0x02, REQ: 0x03, DATA: 0x04, ACK: 0x05,
  CANCEL: 0x06, IDSREQ: 0x07, IDS: 0x08, INV: 0x09, SEG: 0x0f,
});
export const CancelReason = Object.freeze({ HAVE: 1, DECLINED: 2, SUPERSEDED: 3, EXPIRED: 4, NO_SPACE: 5 });

export const LIMITS = Object.freeze({
  ID_LEN: 16, TAG_LEN: 8, SLOT_LEN: 8,
  MAX_CT: 1984,            // octeți de text cifrat per eveniment (plic ≤ 16 fragmente de 128 B)
  FRAG: 128,               // fragment canonic: aceleași limite la orice releu ⇒ reluare cu have_mask
  MAX_FRAGS: 16,           // fragmente per eveniment
  MIN_MTU: 64, MAX_MTU: 4096,
  MAX_TTL_MIN: 7 * 24 * 60,
  MAX_BLOOM: 8192,
  MAX_TAGS: 32,
  MAX_LIST: 255,
  BUCKETS: 16,
});

export class CodecError extends Error {
  constructor(msg) { super(msg); this.name = 'CodecError'; }
}
const need = (cond, msg) => { if (!cond) throw new CodecError(msg); };

// ---------- utilitare ----------
class W {
  constructor() { this.parts = []; this.len = 0; }
  u8(v) { const b = Buffer.alloc(1); b.writeUInt8(v); return this.push(b); }
  u16(v) { const b = Buffer.alloc(2); b.writeUInt16BE(v); return this.push(b); }
  u32(v) { const b = Buffer.alloc(4); b.writeUInt32BE(v >>> 0); return this.push(b); }
  bytes(b, n) { if (n !== undefined) need(b.length === n, `lungime ${b.length}≠${n}`); return this.push(Buffer.from(b)); }
  push(b) { this.parts.push(b); this.len += b.length; return this; }
  done() { return Buffer.concat(this.parts, this.len); }
}
class R {
  constructor(buf) { this.b = buf; this.o = 0; }
  left() { return this.b.length - this.o; }
  take(n) { need(this.left() >= n, 'cadru trunchiat'); const s = this.b.subarray(this.o, this.o + n); this.o += n; return s; }
  u8() { return this.take(1).readUInt8(0); }
  u16() { return this.take(2).readUInt16BE(0); }
  u32() { return this.take(4).readUInt32BE(0); }
  bytes(n) { return Buffer.from(this.take(n)); }
  end() { need(this.left() === 0, `${this.left()} octeți în plus`); }
}

// ---------- Plic ----------
// ver u8 | type u8 | flags u8 | id[16] | gtag[8] | created u32 | ttlMin u16
//   | (REPLACEABLE: slot[8] | seq u32) | ctLen u16 | ct[ctLen]
export function encodeEnvelopeHeader(e) {
  need(Object.values(EvType).includes(e.type), 'tip necunoscut');
  need(e.ttlMin >= 1 && e.ttlMin <= LIMITS.MAX_TTL_MIN, 'ttl invalid');
  need(e.ctLen >= 16 && e.ctLen <= LIMITS.MAX_CT, 'ctLen invalid');
  const w = new W().u8(VERSION).u8(e.type).u8(e.flags)
    .bytes(e.id, 16).bytes(e.gtag, 8).u32(e.created).u16(e.ttlMin);
  if (e.flags & EvFlag.REPLACEABLE) w.bytes(e.slot, 8).u32(e.seq);
  return w.u16(e.ctLen).done();
}

export function encodeEnvelope(e) {
  const h = encodeEnvelopeHeader({ ...e, ctLen: e.ct.length });
  return Buffer.concat([h, e.ct]);
}

export function decodeEnvelope(buf) {
  const r = new R(buf);
  const ver = r.u8(); need(ver === VERSION, `versiune ${ver}`);
  const type = r.u8(); need(Object.values(EvType).includes(type), `tip ${type}`);
  const flags = r.u8(); need((flags & ~EvFlag.REPLACEABLE) === 0, 'flag rezervat setat');
  const id = r.bytes(16), gtag = r.bytes(8), created = r.u32(), ttlMin = r.u16();
  need(ttlMin >= 1 && ttlMin <= LIMITS.MAX_TTL_MIN, 'ttl invalid');
  let slot = null, seq = 0;
  if (flags & EvFlag.REPLACEABLE) { slot = r.bytes(8); seq = r.u32(); }
  need((type !== EvType.POS && type !== EvType.PRESENCE) || slot, 'eveniment înlocuibil fără slot');
  const ctLen = r.u16(); need(ctLen >= 16 && ctLen <= LIMITS.MAX_CT, 'ctLen invalid');
  const headerLen = r.o;
  const ct = r.bytes(ctLen); r.end();
  return { type, flags, id, gtag, created, ttlMin, slot, seq, ct, header: Buffer.from(buf.subarray(0, headerLen)), raw: Buffer.from(buf) };
}

export const expiresAt = (e) => e.created + e.ttlMin * 60;

// ---------- Cadre ----------
const hdr = (t) => new W().u8(VERSION).u8(t);
const idList = (w, ids) => { need(ids.length <= LIMITS.MAX_LIST, 'listă prea lungă'); w.u8(ids.length); ids.forEach((i) => w.bytes(i, 16)); return w; };
const readIds = (r) => { const n = r.u8(); const out = []; for (let i = 0; i < n; i++) out.push(r.bytes(16)); return out; };

export function encodeFrame(f) {
  switch (f.t) {
    case FrType.HELLO:
      return hdr(f.t).u8(f.verMin).u8(f.verMax).u16(f.caps).bytes(f.eph, 8).u16(f.mtu).u16(f.kbps)
        .u8(f.battery).u8(f.storeFree).u8(f.load).u8(f.contacts).u16(f.stableS).u8(f.role).done();
    case FrType.SUMMARY: {
      const w = hdr(f.t).u8(f.flags);
      need(f.tags.length <= LIMITS.MAX_TAGS, 'prea multe taguri');
      w.u8(f.tags.length); f.tags.forEach((t) => w.bytes(t, 8));
      w.u32(f.held); if (f.flags & 4) w.u32(f.cutoff);
      w.u8(f.k).u16(f.bloom.length).bytes(f.bloom);
      need(f.buckets.length === 0 || f.buckets.length === LIMITS.BUCKETS, 'număr de bucket-uri');
      w.u8(f.buckets.length); f.buckets.forEach((b) => w.u16(b.count).bytes(b.fp, 8));
      return w.done();
    }
    case FrType.REQ: {
      const w = hdr(f.t); need(f.items.length <= LIMITS.MAX_LIST, 'listă');
      w.u8(f.items.length); f.items.forEach((it) => w.bytes(it.id, 16).u16(it.have)); return w.done();
    }
    case FrType.DATA:
      return hdr(f.t).bytes(f.id, 16).u8(f.idx).u8(f.cnt).u8(f.hops).u16(f.total).bytes(f.chunk).done();
    case FrType.ACK: return idList(hdr(f.t).u8(f.kind), f.ids).done();
    case FrType.CANCEL: return idList(hdr(f.t).u8(f.reason), f.ids).done();
    case FrType.IDSREQ: return hdr(f.t).u16(f.mask).done();
    case FrType.IDS: return idList(hdr(f.t).u8(f.bucket).u8(f.last ? 1 : 0), f.ids).done();
    case FrType.INV: {
      const w = hdr(f.t); need(f.items.length <= LIMITS.MAX_LIST, 'listă');
      w.u8(f.items.length); f.items.forEach((it) => w.bytes(it.id, 16).bytes(it.gtag, 8).u8(it.type)); return w.done();
    }
    case FrType.SEG:
      return hdr(f.t).u16(f.seq).u8(f.idx).u8(f.cnt).bytes(f.bytes).done();
    default: throw new CodecError(`cadru necunoscut ${f.t}`);
  }
}

export function decodeFrame(buf) {
  const r = new R(buf);
  const ver = r.u8(); need(ver === VERSION, `versiune ${ver}`);
  const t = r.u8(); let f;
  switch (t) {
    case FrType.HELLO:
      f = { t, verMin: r.u8(), verMax: r.u8(), caps: r.u16(), eph: r.bytes(8), mtu: r.u16(), kbps: r.u16(),
        battery: r.u8(), storeFree: r.u8(), load: r.u8(), contacts: r.u8(), stableS: r.u16(), role: r.u8() };
      need(f.verMin <= f.verMax, 'interval versiuni');
      need(f.mtu >= LIMITS.MIN_MTU && f.mtu <= LIMITS.MAX_MTU, 'mtu');
      need(f.battery <= 100 || f.battery === 255, 'baterie');
      need(f.role <= 2, 'rol');
      break;
    case FrType.SUMMARY: {
      const flags = r.u8(); const nt = r.u8(); need(nt <= LIMITS.MAX_TAGS, 'taguri');
      const tags = []; for (let i = 0; i < nt; i++) tags.push(r.bytes(8));
      const held = r.u32(); const cutoff = flags & 4 ? r.u32() : undefined; const k = r.u8(); need(k <= 16, 'k'); const bl = r.u16(); need(bl <= LIMITS.MAX_BLOOM, 'bloom');
      const bloom = r.bytes(bl); const nb = r.u8(); need(nb === 0 || nb === LIMITS.BUCKETS, 'bucket-uri');
      const buckets = []; for (let i = 0; i < nb; i++) buckets.push({ count: r.u16(), fp: r.bytes(8) });
      f = { t, flags, tags, held, k, bloom, buckets }; if (flags & 4) f.cutoff = cutoff; break;
    }
    case FrType.REQ: {
      const n = r.u8(); const items = [];
      for (let i = 0; i < n; i++) items.push({ id: r.bytes(16), have: r.u16() });
      f = { t, items }; break;
    }
    case FrType.DATA: {
      const id = r.bytes(16), idx = r.u8(), cnt = r.u8(), hops = r.u8(), total = r.u16();
      need(cnt >= 1 && cnt <= LIMITS.MAX_FRAGS && idx < cnt, 'fragment');
      need(total <= LIMITS.MAX_CT + 64, 'total');
      const chunk = r.bytes(r.left());
      need(cnt === Math.ceil(total / LIMITS.FRAG), 'cnt incoerent cu total');
      need(chunk.length === (idx < cnt - 1 ? LIMITS.FRAG : total - (cnt - 1) * LIMITS.FRAG), 'lungime fragment');
      f = { t, id, idx, cnt, hops, total, chunk }; break;
    }
    case FrType.ACK: f = { t, kind: r.u8(), ids: readIds(r) }; break;
    case FrType.CANCEL: f = { t, reason: r.u8(), ids: readIds(r) }; need(f.reason >= 1 && f.reason <= 5, 'motiv'); break;
    case FrType.IDSREQ: f = { t, mask: r.u16() }; break;
    case FrType.IDS: { const bucket = r.u8(); need(bucket < LIMITS.BUCKETS, 'bucket'); f = { t, bucket, last: r.u8() === 1, ids: readIds(r) }; break; }
    case FrType.INV: {
      const n = r.u8(); const items = [];
      for (let i = 0; i < n; i++) items.push({ id: r.bytes(16), gtag: r.bytes(8), type: r.u8() });
      f = { t, items }; break;
    }
    case FrType.SEG: {
      f = { t, seq: r.u16(), idx: r.u8(), cnt: r.u8(), bytes: r.bytes(r.left()) };
      need(f.cnt >= 1 && f.cnt <= 64 && f.idx < f.cnt && f.bytes.length > 0, 'segment'); break;
    }
    default: throw new CodecError(`cadru necunoscut ${t}`);
  }
  r.end();
  return f;
}

export const DATA_OVERHEAD = 2 + 16 + 1 + 1 + 1 + 2;
export const SEG_OVERHEAD = 2 + 2 + 1 + 1;

// Fragmente canonice de LIMITS.FRAG octeți: limitele nu depind de MTU, deci un receptor poate relua
// de la alt releu cerând doar fragmentele lipsă. Legăturile cu MTU < DATA_OVERHEAD+FRAG folosesc SEG.
export function fragmentCount(envLen) { return Math.ceil(envLen / LIMITS.FRAG); }
export function fragment(id, env, hops, onlyMissingMask = 0) {
  const cnt = fragmentCount(env.length);
  need(cnt <= LIMITS.MAX_FRAGS, `necesită ${cnt} fragmente > ${LIMITS.MAX_FRAGS}`);
  const out = [];
  for (let i = 0; i < cnt; i++) {
    if (onlyMissingMask & (1 << i)) continue;
    out.push({ t: FrType.DATA, id, idx: i, cnt, hops, total: env.length, chunk: env.subarray(i * LIMITS.FRAG, (i + 1) * LIMITS.FRAG) });
  }
  return out;
}
