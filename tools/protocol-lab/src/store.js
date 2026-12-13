// Stocare durabilă: jurnal append-only. Înregistrare = len u32 | crc32 u32 | tip u8 | payload.
// La încărcare se reia jurnalul. Prima înregistrare parțială sau coruptă oprește citirea și coada e trunchiată:
// o scriere întreruptă de kill nu corupe datele anterioare. O scriere confirmată (append revenit) a trecut prin fsync.
import fs from 'node:fs';
import path from 'node:path';
import zlib from 'node:zlib';
import { decodeEnvelope, expiresAt, EvType } from './codec.js';

const REC = { PUT: 1, DEL: 2, KV: 3, KVDEL: 4 };

function frameRec(type, payload) {
  const body = Buffer.concat([Buffer.from([type]), payload]);
  const h = Buffer.alloc(8); h.writeUInt32BE(body.length, 0); h.writeUInt32BE(zlib.crc32(body), 4);
  return Buffer.concat([h, body]);
}
function parseRecs(buf) {
  const out = []; let o = 0;
  while (o + 8 <= buf.length) {
    const len = buf.readUInt32BE(o), crc = buf.readUInt32BE(o + 4);
    if (len < 1 || len > 1 << 20 || o + 8 + len > buf.length) break;
    const body = buf.subarray(o + 8, o + 8 + len);
    if (zlib.crc32(body) !== crc) break;
    out.push({ type: body[0], p: Buffer.from(body.subarray(1)) }); o += 8 + len;
  }
  return { recs: out, validLen: o };
}

export class FileBackend {
  constructor(file, { fsync = true } = {}) {
    this.file = file; this.fsync = fsync;
    fs.mkdirSync(path.dirname(file), { recursive: true });
    const buf = fs.existsSync(file) ? fs.readFileSync(file) : Buffer.alloc(0);
    const { recs, validLen } = parseRecs(buf);
    this.recovered = recs; this.truncated = buf.length - validLen;
    if (this.truncated) fs.truncateSync(file, validLen);
    this.fd = fs.openSync(file, 'a'); this.size = validLen;
  }
  append(rec) { fs.writeSync(this.fd, rec); if (this.fsync) fs.fsyncSync(this.fd); this.size += rec.length; }
  rewrite(recs) {
    const tmp = this.file + '.tmp'; const fd = fs.openSync(tmp, 'w');
    for (const r of recs) fs.writeSync(fd, r);
    fs.fsyncSync(fd); fs.closeSync(fd); fs.closeSync(this.fd);
    fs.renameSync(tmp, this.file);
    this.fd = fs.openSync(this.file, 'a'); this.size = recs.reduce((a, r) => a + r.length, 0);
  }
  close() { fs.closeSync(this.fd); }
}

// Backend de simulare: obiectul supraviețuiește „restartului” nodului, iar starea din RAM nu.
export class MemBackend {
  constructor() { this.buf = []; this.size = 0; this.recovered = []; this.truncated = 0; }
  reopen() { const { recs } = parseRecs(Buffer.concat(this.buf)); this.recovered = recs; return this; }
  append(rec) { this.buf.push(rec); this.size += rec.length; }
  rewrite(recs) { this.buf = [...recs]; this.size = recs.reduce((a, r) => a + r.length, 0); }
  close() {}
}

const hex = (b) => b.toString('hex');

export class EventStore {
  constructor(backend, { maxBytes = 4 << 20, groupQuota = 0.5 } = {}) {
    this.be = backend; this.maxBytes = maxBytes; this.groupQuota = groupQuota;
    this.events = new Map();   // idHex -> { env, raw, hops, origin, recvAt }
    this.slots = new Map();    // slotHex -> idHex
    this.seen = new Map();     // idHex -> expires (tombstone: nu se mai acceptă)
    this.kv = new Map();
    this.bytes = 0; this.byTag = new Map();
    this.epoch = 0;            // versiune a mulțimii de evenimente: crește la orice put/delete real
    this.lastChangeS = 0;      // ultima secundă în care mulțimea s-a schimbat (pentru fereastra de cutoff a CHECK)
    for (const r of backend.recovered) this.#apply(r.type, r.p);
    backend.recovered = [];
  }

  #apply(type, p) {
    if (type === REC.PUT) {
      const hops = p[0], origin = p[1] === 1, recvAt = p.readUInt32BE(2);
      const env = decodeEnvelope(p.subarray(6)); this.#index(env, { hops, origin, recvAt });
    } else if (type === REC.DEL) {
      const id = hex(p.subarray(0, 16)); this.#unindex(id); this.seen.set(id, p.readUInt32BE(17));
    } else if (type === REC.KV) {
      const kl = p[0]; this.kv.set(p.subarray(1, 1 + kl).toString(), Buffer.from(p.subarray(1 + kl)));
    } else if (type === REC.KVDEL) {
      this.kv.delete(p.subarray(1, 1 + p[0]).toString());
    }
  }
  #index(env, meta) {
    const id = hex(env.id);
    this.events.set(id, { env, raw: env.raw, ...meta });
    if (env.slot) this.slots.set(hex(env.slot), id);
    this.bytes += env.raw.length;
    this.epoch++;
    const t = hex(env.gtag); this.byTag.set(t, (this.byTag.get(t) ?? 0) + env.raw.length);
  }
  #unindex(id) {
    const e = this.events.get(id); if (!e) return;
    this.events.delete(id); this.bytes -= e.raw.length;
    this.epoch++;
    const t = hex(e.env.gtag); this.byTag.set(t, this.byTag.get(t) - e.raw.length);
    if (e.env.slot && this.slots.get(hex(e.env.slot)) === id) this.slots.delete(hex(e.env.slot));
  }

  has(id) { return this.events.has(typeof id === 'string' ? id : hex(id)); }
  known(id) { const h = typeof id === 'string' ? id : hex(id); return this.events.has(h) || this.seen.has(h); }
  get(id) { return this.events.get(typeof id === 'string' ? id : hex(id)); }

  // Rezultat: 'stored' | 'dup' | 'stale' | 'expired' | 'no_space'
  put(env, { hops = 0, origin = false, now, isForeign = false }) {
    const id = hex(env.id);
    if (this.events.has(id) || this.seen.has(id)) return 'dup';
    if (expiresAt(env) < now) return 'expired';
    if (env.slot) {
      const cur = this.slots.get(hex(env.slot));
      if (cur) {
        const c = this.events.get(cur).env;
        if (c.seq >= env.seq) { this.#del(env.id, 3, expiresAt(env)); return 'stale'; }
        this.#del(c.id, 3, expiresAt(c));
      }
    }
    if (!this.#makeRoom(env, isForeign, origin, now)) return 'no_space';
    const p = Buffer.alloc(6); p[0] = hops; p[1] = origin ? 1 : 0; p.writeUInt32BE(now >>> 0, 2);
    this.be.append(frameRec(REC.PUT, Buffer.concat([p, env.raw])));
    this.#index(env, { hops, origin, recvAt: now });
    // Doar evenimentele intrate în verificarea exactă (non-slot, i.e. non-poziție) extind fereastra de cutoff.
    // max(sosire, creare) fiindcă fereastra de 10 s a CHECK se raportează la env.created (ceasul creatorului).
    if (!env.slot) this.lastChangeS = Math.max(this.lastChangeS, now, env.created);
    this.#maybeCompact();
    return 'stored';
  }
  #del(idBuf, reason, expires) {
    const p = Buffer.alloc(21); idBuf.copy(p, 0); p[16] = reason; p.writeUInt32BE(expires >>> 0, 17);
    this.be.append(frameRec(REC.DEL, p)); this.#unindex(hex(idBuf)); this.seen.set(hex(idBuf), expires);
  }
  delete(idBuf, reason = 1) { const e = this.get(idBuf); this.#del(idBuf, reason, e ? expiresAt(e.env) : 0); }

  // Cotă: evenimentele unui singur tag de grup străin nu pot ocupa mai mult de groupQuota din spațiu.
  // Evacuare: întâi străine expirate sau cele mai vechi poziții străine. Nu evacuăm niciodată propriile evenimente.
  #makeRoom(env, isForeign, origin, now) {
    const need = env.raw.length;
    if (isForeign && (this.byTag.get(hex(env.gtag)) ?? 0) + need > this.maxBytes * this.groupQuota) return false;
    if (this.bytes + need <= this.maxBytes) return true;
    this.sweep(now);
    const victims = [...this.events.values()].filter((e) => !e.origin)
      .sort((a, b) => (prioOf(a.env.type) - prioOf(b.env.type)) || (a.recvAt - b.recvAt));
    for (const v of victims) {
      if (this.bytes + need <= this.maxBytes) break;
      if (!origin && prioOf(v.env.type) > prioOf(env.type)) break;
      this.#del(v.env.id, 5, expiresAt(v.env));
    }
    return this.bytes + need <= this.maxBytes;
  }

  sweep(now) {
    for (const [id, e] of this.events) if (expiresAt(e.env) < now) this.#del(e.env.id, 4, expiresAt(e.env));
    for (const [id, exp] of this.seen) if (exp < now) this.seen.delete(id);
  }

  setKV(k, v) { const kb = Buffer.from(k); this.be.append(frameRec(REC.KV, Buffer.concat([Buffer.from([kb.length]), kb, v]))); this.kv.set(k, Buffer.from(v)); }
  delKV(k) { const kb = Buffer.from(k); this.be.append(frameRec(REC.KVDEL, Buffer.concat([Buffer.from([kb.length]), kb]))); this.kv.delete(k); }
  getKV(k) { return this.kv.get(k); }
  getJSON(k) { const v = this.kv.get(k); return v ? JSON.parse(v.toString()) : undefined; }
  setJSON(k, o) { this.setKV(k, Buffer.from(JSON.stringify(o))); }

  #maybeCompact() {
    let live = 0; for (const e of this.events.values()) live += e.raw.length + 14;
    if (this.be.size < 2 * live + 256 * 1024) return;
    this.compact();
  }
  compact() {
    const recs = [];
    for (const e of this.events.values()) {
      const p = Buffer.alloc(6); p[0] = e.hops; p[1] = e.origin ? 1 : 0; p.writeUInt32BE(e.recvAt >>> 0, 2);
      recs.push(frameRec(REC.PUT, Buffer.concat([p, e.raw])));
    }
    for (const [id, exp] of this.seen) { const p = Buffer.alloc(21); Buffer.from(id, 'hex').copy(p); p[16] = 1; p.writeUInt32BE(exp >>> 0, 17); recs.push(frameRec(REC.DEL, p)); }
    for (const [k, v] of this.kv) { const kb = Buffer.from(k); recs.push(frameRec(REC.KV, Buffer.concat([Buffer.from([kb.length]), kb, v]))); }
    this.be.rewrite(recs);
  }
}

// Prioritate: SOS > anulare SOS > mesaj > confirmare > rotație cheie > poziție. Folosită la evacuare și programare.
export function prioOf(type) {
  switch (type) {
    case EvType.SOS: case EvType.SOS_CANCEL: return 5;
    case EvType.KEYROT: case EvType.ROSTER: return 4;
    case EvType.MSG: return 3;
    case EvType.RCPT: return 2;
    case EvType.POS: case EvType.PRESENCE: return 1;
    default: return 0;
  }
}
