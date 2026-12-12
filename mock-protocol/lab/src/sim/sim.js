// Simulator determinist (aceeași sămânță ⇒ aceleași legături, pierderi și ID-uri). Rezultatele sunt SIMULARE, nu măsurători.
import { MeshNode } from '../node.js';
import { MemBackend } from '../store.js';
import { EvType } from '../codec.js';
import * as C from '../crypto.js';

export const T0 = 1_800_000_000; // dată sintetică (2027), evită orice legătură cu momente reale

export function mulberry32(seed) {
  let a = seed >>> 0;
  return () => { a = (a + 0x6d2b79f5) >>> 0; let t = a; t = Math.imul(t ^ (t >>> 15), t | 1); t ^= t + Math.imul(t ^ (t >>> 7), t | 61); return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };
}
export const rngBytes = (rand) => (n) => { const b = Buffer.alloc(n); for (let i = 0; i < n; i++) b[i] = Math.floor(rand() * 256); return b; };

export const pct = (arr, p) => { if (!arr.length) return null; const s = [...arr].sort((a, b) => a - b); return s[Math.min(s.length - 1, Math.ceil((p / 100) * s.length) - 1)]; };

export class World {
  constructor({ seed = 1, dt = 0.25, linkBps = 20_000, nodeBps = 30_000, loss = 0.0, frameOverhead = 7, opts = {}, cx = C } = {}) {
    this.rand = mulberry32(seed); this.t = 0; this.dt = dt;
    this.linkBps = linkBps; this.nodeBps = nodeBps; this.loss = loss; this.frameOverhead = frameOverhead;
    this.opts = opts; this.cx = cx;
    this.nodes = new Map(); this.links = new Map(); // "a|b" -> {a,b,since}
    this.m = { published: new Map(), display: [], dupDisplay: 0, posReversal: 0, bytes: { local: 0, inter: 0, ctrl: 0, data: 0 }, frames: 0, lost: 0, lastPosSeq: new Map(), receipts: 0, custodyFirst: new Map(), storedAt: new Map(), storedFrom: new Map() };
    this.down = new Set(); this.bpsOverride = new Map(); this.credit = new Map();
  }
  now() { return T0 + this.t; }

  addNode(name, { me, groups, cluster, env = {}, opts = {} }) {
    const backend = new MemBackend();
    const rec = { name, me, cluster, backend, env, opts: { ...this.opts, ...opts } };
    rec.node = this.#mk(rec, groups);
    this.nodes.set(name, rec);
    return rec.node;
  }
  #mk(rec, groups) {
    const w = this;
    return new MeshNode({
      name: rec.name, me: rec.me, groups, backend: rec.backend, now: () => w.now(), rng: rngBytes(w.rand), opts: rec.opts, env: rec.env, cx: w.cx,
      hooks: {
        onPublish: (n, env) => w.m.published.set(env.id.toString('hex'), { t: w.t, type: env.type, from: n.name, gtag: env.gtag.toString('hex'), seq: env.seq }),
        onDisplay: (n, ev) => w.#onDisplay(n, ev),
        onReceipt: () => w.m.receipts++,
        onStored: (n, env, from) => { const k = `${n.name}|${env.id.toString('hex')}`; w.m.storedAt.set(k, w.t); if (from) w.m.storedFrom.set(k, from); },
        onCustody: (n, id) => { if (!w.m.custodyFirst.has(id)) w.m.custodyFirst.set(id, w.t); },
      },
    });
  }
  #onDisplay(n, ev) {
    const key = `${n.name}|${ev.id}`;
    this.m.displaySeen ??= new Set();
    if (this.m.displaySeen.has(key)) { this.m.dupDisplay++; return; }
    this.m.displaySeen.add(key);
    if (ev.type === 'pos') {
      const k = `${n.name}|${ev.from}`; const last = this.m.lastPosSeq.get(k) ?? -1;
      if (ev.seq < last) this.m.posReversal++;
      this.m.lastPosSeq.set(k, Math.max(last, ev.seq));
    }
    const pub = this.m.published.get(ev.id);
    // ultimul hop: de la momentul în care o rută directă exista ȘI vecinul avea evenimentul, până la afișare
    const from = this.m.storedFrom.get(key); let lastHop = null;
    if (from) { const l = this.links.get(this.key(from, n.name)); const had = this.m.storedAt.get(`${from}|${ev.id}`); if (l != null && had != null) lastHop = this.t - Math.max(l.since, had); }
    this.m.display.push({ node: n.name, id: ev.id, type: ev.type, t: this.t, lat: pub ? this.t - pub.t : null, lastHop });
    this.onDisplay?.(n, ev);
  }

  // Restart: starea din RAM se pierde, jurnalul rămâne (backend.reopen()). Sesiunile vecinilor cad.
  restart(name) {
    const rec = this.nodes.get(name);
    for (const k of [...this.links.keys()]) { const [a, b] = k.split('|'); if (a === name || b === name) this.unlink(a, b); }
    rec.backend.reopen();
    rec.node = this.#mk(rec, []);
    return rec.node;
  }
  kill(name) { for (const k of [...this.links.keys()]) { const [a, b] = k.split('|'); if (a === name || b === name) this.unlink(a, b); } this.down.add(name); }
  revive(name) { this.down.delete(name); return this.restart(name); }

  key(a, b) { return a < b ? `${a}|${b}` : `${b}|${a}`; }
  link(a, b) {
    const k = this.key(a, b); if (this.links.has(k) || this.down.has(a) || this.down.has(b)) return;
    this.links.set(k, { a, b, since: this.t });
    this.nodes.get(a).node.linkUp(b); this.nodes.get(b).node.linkUp(a);
  }
  unlink(a, b) {
    const k = this.key(a, b); if (!this.links.delete(k)) return;
    this.nodes.get(a).node.linkDown(b); this.nodes.get(b).node.linkDown(a);
  }
  setLinks(pairs) {
    const want = new Set(pairs.map(([a, b]) => this.key(a, b)));
    for (const k of [...this.links.keys()]) if (!want.has(k)) { const [a, b] = k.split('|'); this.unlink(a, b); }
    for (const [a, b] of pairs) this.link(a, b);
  }

  step() {
    this.t = Math.round((this.t + this.dt) * 1000) / 1000;
    const deg = new Map();
    for (const l of this.links.values()) { deg.set(l.a, (deg.get(l.a) ?? 0) + 1); deg.set(l.b, (deg.get(l.b) ?? 0) + 1); }
    const order = [...this.links.values()];
    // ordinea legăturilor alternează determinist, ca să nu favorizăm mereu aceeași pereche
    if (Math.floor(this.t / this.dt) % 2) order.reverse();
    for (const l of order) for (const [x, y] of [[l.a, l.b], [l.b, l.a]]) {
      const src = this.nodes.get(x), dst = this.nodes.get(y);
      const lbps = this.bpsOverride.get(this.key(x, y)) ?? this.linkBps;
      // token bucket per direcție: creditul neutilizat se acumulează (plafon 1 s), deci și un cadru > bugetul unui pas trece
      const dk = `${x}>${y}`; const rate = Math.min(lbps, this.nodeBps / deg.get(x));
      const credit = Math.min(rate, (this.credit.get(dk) ?? 0) + rate * this.dt);
      const frames = src.node.pull(y, Math.floor(credit));
      this.credit.set(dk, credit - frames.reduce((a, f) => a + f.length, 0));
      const inter = src.cluster !== dst.cluster;
      for (const f of frames) {
        const b = f.length + this.frameOverhead; this.m.frames++;
        if (inter) this.m.bytes.inter += b; else this.m.bytes.local += b;
        if (f[1] === 0x04) this.m.bytes.data += b; else this.m.bytes.ctrl += b;
        if (this.loss && this.rand() < this.loss) { this.m.lost++; continue; }
        if (!this.links.has(this.key(x, y))) break;
        dst.node.receive(x, f);
      }
    }
    if (Math.abs(this.t - Math.round(this.t)) < 1e-9) for (const [n, r] of this.nodes) if (!this.down.has(n)) r.node.tick();
  }
  runUntil(t, each) { while (this.t < t - 1e-9) { this.step(); each?.(this); } }
  node(n) { return this.nodes.get(n).node; }
  txByType() { const o = {}; for (const r of this.nodes.values()) for (const [t, b] of Object.entries(r.node.stats.tx)) o[t] = (o[t] ?? 0) + b; return o; }
  totalBytes() { return this.m.bytes.local + this.m.bytes.inter; }
}

export { EvType };
