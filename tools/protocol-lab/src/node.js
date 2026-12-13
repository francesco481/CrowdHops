// Motorul protocolului v1, independent de transport.
// Transportul apelează: linkUp(peer) · receive(peer, bytes) · pull(peer, bugetOcteți) → [bytes] · linkDown(peer) · tick().
// Nodul nu știe dacă dedesubt e simulator, TCP/LAN sau BLE.
import crypto from 'node:crypto';
import {
  FrType, EvType, CancelReason, LIMITS, VERSION, encodeFrame, decodeFrame, decodeEnvelope, fragment,
  fragmentCount, expiresAt, SEG_OVERHEAD, CodecError,
} from './codec.js';
import * as C from './crypto.js';
import { EventStore, prioOf } from './store.js';
import { buildBloom, bloomHas, buildBuckets, diffBuckets, bucketOf, BLOOM_K } from './summary.js';
import { scoreOf, decideRole, Role } from './cluster.js';

const hex = (b) => b.toString('hex');
const unhex = (s) => Buffer.from(s, 'hex');
const SF = { INTEREST_ALL: 1, HAS_BLOOM: 2, CHECK: 4 };
const CLASSES = [5, 4, 3, 2, 1];
const WEIGHT = { 5: 8, 4: 4, 3: 4, 2: 2, 1: 2 }; // DRR: fiecare clasă nevidă primește quantum ⇒ fără înfometare
export const DEFAULTS = Object.freeze({
  mode: 'cluster',          // 'cluster' | 'sync' (fără lider, toți cară tot) | 'flood' (retransmitere simplă)
  mtu: 180, kbps: 160,
  hopLimit: 8, maxCopies: 4,
  ttlMin: { [EvType.MSG]: 360, [EvType.POS]: 30, [EvType.SOS]: 120, [EvType.SOS_CANCEL]: 120, [EvType.RCPT]: 60, [EvType.KEYROT]: 1440, [EvType.ROSTER]: 1440, [EvType.PRESENCE]: 10 },
  futureSkewS: 120, staleAfterS: 1800,
  rcptBatchS: 10, rcptMax: 32,
  helloEveryS: 15, maxChecks: 3,
  maxNewPerMinPerPeer: 240, reasmBytes: 64 * 1024,
  storeBytes: 4 << 20,
});

export class MeshNode {
  constructor({ name, me, groups = [], backend, now, rng = crypto.randomBytes, opts = {}, env = {}, cx = C, hooks = {} }) {
    this.name = name; this.me = me; this.nowFn = now; this.rng = rng; this.cx = cx;
    this.o = { ...DEFAULTS, ...opts, ttlMin: { ...DEFAULTS.ttlMin, ...(opts.ttlMin ?? {}) } };
    this.env = { battery: 100, ...env };   // parametri fizici observabili (simulați sau citiți de pe dispozitiv)
    this.hooks = hooks;
    this.store = new EventStore(backend, { maxBytes: this.o.storeBytes });
    this.groups = new Map();
    this.#loadGroups();
    for (const g of groups) if (!this.groups.has(hex(g.gid))) this.#setGroup(g, true); // persistat ⇒ supraviețuiește restartului
    this.sessions = new Map();
    this.reasm = new Map(); this.reasmBytes = 0;
    this.pendingRcpt = new Map();
    this.custody = new Map();     // idHex -> Set(peer) cu ACK de custodie (în RAM; informativ)
    this.fwdCount = new Map();    // idHex -> număr de relee cărora le-am predat custodia
    this.role = Role.MEMBER; this.roleSince = -1e9; this.recentContacts = new Map();
    this.eph = rng(8); this.ephSince = this.now();
    this.stats = { txBytes: 0, rxBytes: 0, tx: {}, rx: {}, dataTx: 0, ctrlTx: 0, roleChanges: 0, rejected: {} };
    this.ghost = this.store.getJSON('ghost') ?? false;
    for (const [k] of this.store.kv) if (k.startsWith('rcptq:')) { const j = this.store.getJSON(k); this.pendingRcpt.set(k.slice(6), { ids: j.ids.map(unhex), since: j.since }); }
  }
  now() { return this.nowFn(); }
  nowS() { return Math.floor(this.nowFn()); }

  // ---------------- grupuri (persistate în KV pentru restart) ----------------
  #setGroup(g, persist = true) { this.groups.set(hex(g.gid), g); if (persist) this.#saveGroup(g); }
  #saveGroup(g) {
    this.store.setJSON(`group:${hex(g.gid)}`, {
      gid: hex(g.gid), admin: hex(g.admin), cur: g.cur,
      epochs: [...g.epochs].map(([e, v]) => [e, hex(v.key), v.start]),
      members: [...g.members].map(([k, m]) => [k, hex(m.signPub), hex(m.dhPub), m.revokedAt]),
      selfRevoked: !!g.selfRevoked,
    });
  }
  #loadGroups() {
    for (const [k] of this.store.kv) {
      if (!k.startsWith('group:')) continue;
      const j = this.store.getJSON(k);
      const g = { gid: unhex(j.gid), admin: unhex(j.admin), cur: j.cur, epochs: new Map(), members: new Map(), selfRevoked: j.selfRevoked };
      for (const [e, key, start] of j.epochs) g.epochs.set(e, { key: unhex(key), start });
      for (const [mk, sp, dp, rv] of j.members) g.members.set(mk, { signPub: unhex(sp), dhPub: unhex(dp), revokedAt: rv });
      this.groups.set(j.gid, g);
    }
  }
  joinGroup(g) { this.#setGroup(g); }
  myGroups() { return [...this.groups.values()].filter((g) => !g.selfRevoked); }
  // Taguri de interes: ziua curentă și cea precedentă, pentru toate epocile cunoscute.
  myTags() {
    const d = C.dayOf(this.nowS()); const out = [];
    for (const g of this.myGroups()) for (const [, ep] of g.epochs) for (const day of [d, d - 1]) out.push(this.cx.groupTag(ep.key, day));
    return out.slice(0, LIMITS.MAX_TAGS);
  }
  isMine(env) { return this.myTagSet().has(hex(env.gtag)); }
  myTagSet() {
    const d = C.dayOf(this.nowS());
    if (this._tagCache?.day === d && this._tagCache.n === this.#epochCount()) return this._tagCache.set;
    this._tagCache = { day: d, n: this.#epochCount(), set: new Set(this.myTags().map(hex)) };
    return this._tagCache.set;
  }
  #epochCount() { let n = 0; for (const g of this.groups.values()) n += g.epochs.size + (g.selfRevoked ? 100 : 0); return n; }

  // ---------------- API de aplicație ----------------
  #publish(g, type, body, extra = {}) {
    const now = this.nowS();
    const raw = this.cx.sealEvent({ g, me: this.me, type, body, created: now, ttlMin: this.o.ttlMin[type], ...extra, id: this.rng(16) });
    const env = decodeEnvelope(raw);
    const r = this.store.put(env, { hops: this.o.hopLimit, origin: true, now });
    if (r !== 'stored') throw new Error(`publicare eșuată: ${r}`);
    this.hooks.onPublish?.(this, env);
    this.hooks.onStored?.(this, env, null);
    this.#announce(env, null);
    return hex(env.id);
  }
  // Mesaj: ID stabil generat o singură dată, salvat (fsync) înainte de a fi raportat aplicației.
  sendMessage(gidHex, text) {
    const g = this.groups.get(gidHex); const id = this.#publish(g, EvType.MSG, C.msgBody(text));
    this.store.setJSON(`msg:${id}`, { from: hex(this.me.memberId), text, created: this.nowS(), gid: gidHex, mine: true });
    return id;
  }
  sendPosition(gidHex, lat, lon, acc = 10) {
    if (this.ghost) return null;
    const g = this.groups.get(gidHex);
    const last = this.store.getJSON(`seq:${gidHex}`) ?? 0;
    const seq = Math.max(last + 1, this.nowS());          // monoton și peste restart
    this.store.setJSON(`seq:${gidHex}`, seq);
    return this.#publish(g, EvType.POS, C.posBody(lat, lon, acc), { seq });
  }
  // Prezență: „sunt <nume>”, înlocuibilă (un slot per membru), ca vecinii să lege legătura radio de identitate.
  sendPresence(gidHex, name) {
    const last = this.store.getJSON(`pseq:${gidHex}`) ?? 0; const seq = Math.max(last + 1, this.nowS());
    this.store.setJSON(`pseq:${gidHex}`, seq);
    return this.#publish(this.groups.get(gidHex), EvType.PRESENCE, Buffer.from(name.slice(0, 32)), { seq });
  }
  sendSos(gidHex, code = 1) { const id = this.#publish(this.groups.get(gidHex), EvType.SOS, Buffer.from([code])); this.store.setJSON(`sos:${id}`, { from: hex(this.me.memberId), created: this.nowS(), active: true }); return id; }
  cancelSos(gidHex, sosId) {
    this.#applySosCancel(sosId);
    return this.#publish(this.groups.get(gidHex), EvType.SOS_CANCEL, unhex(sosId));
  }
  // Ghost: oprește publicarea și șterge pozițiile proprii încă stocate local. Copiile deja predate nu pot fi rechemate.
  setGhost(on) {
    this.ghost = on; this.store.setJSON('ghost', on);
    if (on) for (const e of [...this.store.events.values()]) if (e.origin && e.env.type === EvType.POS) this.store.delete(e.env.id, 6);
  }
  // Adminul adaugă un membru asociat offline și propagă rosterul celorlalți.
  addMemberAndAnnounce(gidHex, identityPub) {
    const g = this.groups.get(gidHex);
    g.members.set(C.memberIdOf(identityPub.signPub).toString('hex'), { signPub: Buffer.from(identityPub.signPub), dhPub: Buffer.from(identityPub.dhPub), revokedAt: null });
    this.#saveGroup(g);
    return this.#publish(g, EvType.ROSTER, C.rosterBody(g));
  }
  revoke(gidHex, memberIds) {
    const g = this.groups.get(gidHex);
    const { body } = C.buildKeyRotation(g, this.me, memberIds, this.nowS(), this.rng);
    const id = this.#publish(g, EvType.KEYROT, body); // cifrat cu epoca veche, deci revocatul vede doar că a avut loc
    const opened = { senderId: this.me.memberId, body };
    C.applyKeyRotation(g, this.me, opened); this.#saveGroup(g);
    return id;
  }
  // Stare per mesaj: local → custodie la releu → confirmat autentificat de destinatari.
  status(idHex) {
    const r = this.store.getJSON(`rcpt:${idHex}`) ?? [];
    return { saved: this.store.has(idHex) || !!this.store.getJSON(`msg:${idHex}`), custody: this.custody.get(idHex)?.size ?? 0, receipts: r };
  }
  messages() {
    const out = [];
    for (const [k] of this.store.kv) if (k.startsWith('msg:')) out.push({ id: k.slice(4), ...this.store.getJSON(k) });
    return out.sort((a, b) => a.created - b.created || (a.id < b.id ? -1 : 1));
  }
  position(gidHex, memberHex) {
    const p = this.store.getJSON(`pos:${gidHex}:${memberHex}`); if (!p) return null;
    return { ...p, stale: this.nowS() - p.created > this.o.staleAfterS };
  }
  activeSos() { const o = []; for (const [k] of this.store.kv) if (k.startsWith('sos:')) { const s = this.store.getJSON(k); if (s.active) o.push(k.slice(4)); } return o; }

  // ---------------- ingestie și aplicație ----------------
  #ingest(env, hops, from) {
    const now = this.nowS(); const id = hex(env.id);
    if (env.created > now + this.o.futureSkewS) return this.#reject('future', from, env, CancelReason.DECLINED);
    if (expiresAt(env) < now) return this.#reject('expired', from, env, CancelReason.EXPIRED);
    const mine = this.isMine(env);
    if (!mine && !this.#wantsForeign()) return this.#reject('not_interested', from, env, CancelReason.DECLINED);
    if (from && !this.#rateOk(from)) return this.#reject('rate', from, env, CancelReason.NO_SPACE);
    // Pentru grupurile proprii verificăm ÎNAINTE de stocare: o copie modificată de un releu nu ocupă ID-ul
    // (fără tombstone), deci copia autentică de la alt vecin rămâne acceptabilă.
    let opened = null;
    if (mine) {
      try { opened = this.cx.openEvent(env, this.myGroups(), now); } catch (e) {
        const code = e.code ?? 'open'; this.stats.rejected[code] = (this.stats.rejected[code] ?? 0) + 1;
        if (from) { from.peerHas.add(id); from.declinedByMe.add(id); }
        this.hooks.onInvalid?.(this, env, code);
        return;
      }
    }
    const r = this.store.put(env, { hops, now, isForeign: !mine });
    if (r === 'no_space') return this.#reject('no_space', from, env, CancelReason.NO_SPACE);
    if (r === 'stale') { this.stats.rejected.stale = (this.stats.rejected.stale ?? 0) + 1; if (from) this.#ctrl(from, { t: FrType.CANCEL, reason: CancelReason.SUPERSEDED, ids: [env.id] }); return; }
    if (r !== 'stored') return;
    if (from) { if (this.o.mode !== 'flood') from.acks.push(env.id); from.peerHas.add(id); }
    this.hooks.onStored?.(this, env, from?.peer ?? null);
    if (mine) this.#deliverLocal(env, opened);
    this.#announce(env, from);
  }
  #reject(why, from, env, reason) {
    this.stats.rejected[why] = (this.stats.rejected[why] ?? 0) + 1;
    if (from) { from.declinedByMe.add(hex(env.id)); this.#ctrl(from, { t: FrType.CANCEL, reason, ids: [env.id] }); }
  }
  #wantsForeign() { return this.o.mode !== 'cluster' || this.role !== Role.MEMBER; }
  #rateOk(s) {
    const m = Math.floor(this.now() / 60);
    if (s.rateMin !== m) { s.rateMin = m; s.rateN = 0; }
    return ++s.rateN <= this.o.maxNewPerMinPerPeer;
  }

  #deliverLocal(env, o) {
    const id = hex(env.id), gid = hex(o.g.gid), from = hex(o.senderId);
    if (o.senderId.equals(this.me.memberId)) return; // propriul eveniment revenit prin altcineva
    switch (env.type) {
      case EvType.MSG: {
        if (this.store.getJSON(`msg:${id}`)) return;           // dedup și după restart
        const text = o.body.toString('utf8');
        this.store.setJSON(`msg:${id}`, { from, text, created: env.created, gid });
        this.#queueRcpt(gid, env.id);
        this.hooks.onDisplay?.(this, { type: 'msg', id, from, gid, text, created: env.created });
        break;
      }
      case EvType.POS: {
        const k = `pos:${gid}:${from}`; const cur = this.store.getJSON(k);
        if (cur && cur.seq >= env.seq) { this.stats.rejected.pos_old = (this.stats.rejected.pos_old ?? 0) + 1; return; }
        const p = C.parsePos(o.body);
        this.store.setJSON(k, { seq: env.seq, created: env.created, ...p });
        this.hooks.onDisplay?.(this, { type: 'pos', id, from, gid, seq: env.seq, created: env.created });
        break;
      }
      case EvType.SOS: {
        if (this.store.getJSON(`sos:${id}`)) return;
        const cancelled = !!this.store.getJSON(`sosc:${id}`);   // anularea sosită înaintea alertei câștigă
        this.store.setJSON(`sos:${id}`, { from, created: env.created, active: !cancelled });
        this.hooks.onDisplay?.(this, { type: 'sos', id, from, gid, active: !cancelled, created: env.created });
        break;
      }
      case EvType.PRESENCE: {
        const k = `pres:${gid}:${from}`; const cur = this.store.getJSON(k);
        if (cur && cur.seq >= env.seq) return;
        this.store.setJSON(k, { seq: env.seq, created: env.created, name: o.body.toString('utf8') });
        this.hooks.onDisplay?.(this, { type: 'presence', id, from, gid, name: o.body.toString('utf8'), created: env.created });
        break;
      }
      case EvType.SOS_CANCEL: this.#applySosCancel(hex(o.body.subarray(0, 16))); break;
      case EvType.RCPT: {
        for (const mid of C.parseIds(o.body)) {
          const k = `rcpt:${hex(mid)}`; const m = this.store.getJSON(`msg:${hex(mid)}`);
          if (!m?.mine) continue;
          const set = new Set(this.store.getJSON(k) ?? []); if (set.has(from)) continue;
          set.add(from); this.store.setJSON(k, [...set]);
          this.hooks.onReceipt?.(this, { msg: hex(mid), from });
        }
        break;
      }
      case EvType.KEYROT: if (C.applyKeyRotation(o.g, this.me, o) || o.g.selfRevoked) this.#saveGroup(o.g); break;
      case EvType.ROSTER: if (C.applyRoster(o.g, o)) { this.#saveGroup(o.g); this._tagCache = null; } break;
    }
  }
  #applySosCancel(sosId) {
    // Tombstone cu orizont de expirare: păstrat cât o alertă SOS întârziată mai poate sosi (TTL SOS),
    // plus marja de ceas înainte (futureSkewS), fiindcă o alertă cu ceasul autorului înainte expiră mai târziu.
    const horizon = this.nowS() + this.o.ttlMin[EvType.SOS] * 60 + this.o.futureSkewS;
    this.store.setJSON(`sosc:${sosId}`, horizon);
    const s = this.store.getJSON(`sos:${sosId}`); if (s?.active) this.store.setJSON(`sos:${sosId}`, { ...s, active: false });
  }
  // Confirmările în așteptare sunt persistate: un restart înainte de lot nu le pierde.
  #queueRcpt(gid, msgId) {
    const q = this.pendingRcpt.get(gid) ?? { ids: [], since: this.now() }; q.ids.push(msgId); this.pendingRcpt.set(gid, q);
    this.store.setJSON(`rcptq:${gid}`, { ids: q.ids.map(hex), since: q.since });
    if (q.ids.length >= this.o.rcptMax) this.#flushRcpt(gid);
  }
  #flushRcpt(gid) {
    const q = this.pendingRcpt.get(gid); if (!q?.ids.length) return;
    this.pendingRcpt.delete(gid); this.store.delKV(`rcptq:${gid}`);
    if (this.o.mode === 'flood' && this.o.noReceipts) return;
    try {
      this.#publish(this.groups.get(gid), EvType.RCPT, C.idsBody(q.ids));
    } catch {
      // Publicarea a eșuat (ex. no_space): re-pune confirmările în coadă în loc să le pierdem și să aruncăm.
      const cur = this.pendingRcpt.get(gid) ?? { ids: [], since: q.since };
      cur.ids.unshift(...q.ids); this.pendingRcpt.set(gid, cur);
      this.store.setJSON(`rcptq:${gid}`, { ids: cur.ids.map(hex), since: cur.since });
    }
  }

  // ---------------- sesiuni de legătură ----------------
  linkUp(peer) {
    const s = {
      summaryDue: this.now() + 2, summaryDelay: 2, lastSummaryReply: -Infinity,
      peer, up: this.now(), hello: null, mtu: this.o.mtu, interestAll: false, tags: new Set(), gotSummary: false,
      ctrl: [], data: new Map(CLASSES.map((c) => [c, []])), queued: new Set(), deficit: Object.fromEntries(CLASSES.map((c) => [c, 0])),
      peerHas: new Set(), declinedByPeer: new Set(), declinedByMe: new Set(), acks: [], segIn: new Map(), segSeq: 0,
      rr: 0, turn: false, checks: 0, checkSent: false, pendingCheck: null, lastHello: -1e9, rateMin: -1, rateN: 0,
    };
    this.sessions.set(peer, s);
    this.#sendHello(s);
    // Reluare: pentru evenimentele primite parțial cer întâi doar fragmentele lipsă (înaintea rezumatului).
    if (this.o.mode !== 'flood' && this.reasm.size) {
      const items = [...this.reasm].slice(0, 100).map(([id, r]) => ({ id: unhex(id), have: r.mask }));
      this.#ctrl(s, { t: FrType.REQ, items });
    }
    if (this.o.mode === 'flood') { for (const e of this.store.events.values()) this.#enqueue(s, e.env, 0); }
    else this.#sendSummary(s, false);
    return s;
  }
  linkDown(peer) {
    const s = this.sessions.get(peer); if (!s) return;
    this.sessions.delete(peer);
    if (s.hello) this.recentContacts.set(hex(s.hello.eph), this.now());
  }
  #sendHello(s) {
    const cap = this.store.maxBytes;
    this.#ctrl(s, {
      t: FrType.HELLO, verMin: VERSION, verMax: VERSION, caps: 0b111, eph: this.eph, mtu: this.o.mtu, kbps: this.o.kbps,
      battery: Math.round(this.env.battery), storeFree: Math.max(0, Math.round(100 * (1 - this.store.bytes / cap))),
      load: Math.min(255, this.#queuedTotal()), contacts: Math.min(255, this.#contactCount()), stableS: Math.min(65535, Math.round(this.#stableS())),
      role: this.role,
    });
    s.lastHello = this.now();
  }
  #interestTags() { return this.#wantsForeign() ? [] : this.myTags(); }
  #sendSummary(s, check, forcedCutoff) {
    const all = this.#wantsForeign();
    if (check) {
      // Treapta 1: amprentă globală (count + XOR, 8 B în câmpul bloom cu k=0). Treapta 2 (full=true): 16 bucket-uri.
      // Mulțimea stabilizată: doar evenimentele create înainte de cutoff (cele noi circulă prin INV).
      const cutoff = forcedCutoff ?? this.nowS() - 10; s.lastCutoff = cutoff;
      const ids = this.#comparable(s, cutoff);
      const b = buildBuckets(ids);
      const fp = Buffer.alloc(8); for (const x of b) for (let i = 0; i < 8; i++) fp[i] ^= x.fp[i];
      this.#ctrl(s, { t: FrType.SUMMARY, flags: SF.CHECK | (all ? SF.INTEREST_ALL : 0), tags: [], held: ids.length, cutoff, k: 0, bloom: check === 'full' ? Buffer.alloc(0) : fp, buckets: check === 'full' ? b : [] });
      if (check !== 'full') {
        // Count consecutive checks in a bounded window. Lost replies must
        // never exhaust reconciliation for the rest of a BLE session.
        const now = this.now();
        if (s.checkWindow == null || now < s.checkWindow || now - s.checkWindow >= 30) {
          s.checkWindow = now;
          s.checks = 0;
        }
        s.checkSent = true; s.checks++; s.lastCheckAt = now;
      }
      return;
    }
    s.advertisedDay = C.dayOf(this.nowS());
    // Bloom-ul global depinde doar de mulțimea de id-uri (store.epoch) ⇒ memoizat și refolosit de toate sesiunile.
    if (this._bloomCache?.epoch !== this.store.epoch) {
      const ids = [...this.store.events.values()].map((e) => e.env.id);
      this._bloomCache = { epoch: this.store.epoch, held: ids.length, ...buildBloom(ids) };
    }
    const { bloom, k, held } = this._bloomCache;
    this.#ctrl(s, { t: FrType.SUMMARY, flags: SF.HAS_BLOOM | (all ? SF.INTEREST_ALL : 0), tags: this.#interestTags(), held, k, bloom, buckets: [] });
  }
  // Mulțimea comparabilă: evenimentele mele pe care peer-ul le-ar accepta, minus cele refuzate explicit.
  #comparable(s, cutoff = Infinity) {
    const now = this.nowS(); const out = [];
    for (const [id, e] of this.store.events) {
      if (expiresAt(e.env) < now || s.declinedByPeer.has(id)) continue;
      // Pozițiile (înlocuibile, „ultima câștigă”) nu intră în verificarea exactă: se schimbă continuu și sunt
      // retrimise oricum la următoarea publicare. Garanția exactă acoperă MSG, SOS, anulări, confirmări, chei.
      if (e.env.slot || e.env.created >= cutoff) continue;
      if (this.#peerWants(s, e)) out.push(e.env.id);
    }
    return out;
  }
  #peerWants(s, e) {
    if (s.tags.has(hex(e.env.gtag))) return true;
    if (!s.interestAll) return false;
    if (this.isMine(e.env) || e.origin) return true;
    return e.hops > 0 && (this.fwdCount.get(hex(e.env.id)) ?? 0) < this.o.maxCopies;
  }

  receive(peer, bytes) {
    const s = this.sessions.get(peer); if (!s) return;
    this.stats.rxBytes += bytes.length;
    let f; try { f = decodeFrame(bytes); } catch (e) { this.stats.rejected.bad_frame = (this.stats.rejected.bad_frame ?? 0) + 1; return; }
    this.stats.rx[f.t] = (this.stats.rx[f.t] ?? 0) + bytes.length;
    try { this.#onFrame(s, f); } catch (e) {
      if (e instanceof CodecError) { this.stats.rejected.bad_frame = (this.stats.rejected.bad_frame ?? 0) + 1; return; }
      throw e;
    }
  }
  #onFrame(s, f) {
    switch (f.t) {
      case FrType.SEG: {
        const st = s.segIn.get(f.seq) ?? { cnt: f.cnt, parts: [], n: 0 };
        if (st.cnt !== f.cnt || st.parts[f.idx]) return;
        st.parts[f.idx] = f.bytes; st.n++; s.segIn.set(f.seq, st);
        if (s.segIn.size > 8) s.segIn.delete(s.segIn.keys().next().value);
        if (st.n === st.cnt) { s.segIn.delete(f.seq); this.receive(s.peer, Buffer.concat(st.parts)); }
        return;
      }
      case FrType.HELLO:
        if (f.verMax < VERSION || f.verMin > VERSION) { this.linkDown(s.peer); return; }
        s.lastHelloRx = this.now();
        // Alt id efemer pe o sesiune deja salutată: aplicația vecinului a repornit în spatele unei legături
        // radio rămase deschise. O luăm de la capăt, ca la o legătură nouă (HELLO + SUMMARY imediat).
        if (s.hello && !Buffer.from(s.hello.eph).equals(Buffer.from(f.eph))) {
          this.linkDown(s.peer);
          s = this.linkUp(s.peer);
          s.lastHelloRx = this.now(); // sesiunea recreată de linkUp pornește cu lastHelloRx nedefinit
        }
        s.hello = f; s.mtu = Math.min(this.o.mtu, f.mtu);
        this.#updateRole();
        return;
      case FrType.SUMMARY: {
        if (f.flags & SF.CHECK) { s.pendingCheck = f; this.#maybeCheck(s); return; }
        // The peer clock can still show yesterday. Compare only its own
        // advertised tags and bound retries for unchanged replies.
        const today = C.dayOf(this.nowS());
        const tags = new Set(f.tags.map(hex));
        const unchanged = s.receivedDay === today - 1 && this.nowS() % C.DAY < 120 &&
          tags.size > 0 && tags.size === s.tags.size && [...tags].every(tag => s.tags.has(tag));
        if (!unchanged) s.receivedDay = today;
        s.ctrl = s.ctrl.filter(b => b[1] !== FrType.REQ || b[2] !== 0);
        const initial = !s.gotSummary;
        s.interestAll = !!(f.flags & SF.INTEREST_ALL); s.tags = tags; s.gotSummary = true;
        s.checks = 0; s.checkSent = false;
        // CHECK excludes the newest ten seconds. Confirm a bounded number
        // of urgent Bloom hits via INV instead of assuming custody.
        const probes = [];
        const cutoff = this.nowS() - 10;
        for (const e of this.#byPrio()) {
          const id = hex(e.env.id);
          if (s.peerHas.has(id) || s.declinedByPeer.has(id)) continue;
          if (bloomHas(f.bloom, f.k, e.env.id)) {
            if (initial && e.env.created >= cutoff &&
                (e.env.type === EvType.SOS || e.env.type === EvType.SOS_CANCEL) &&
                this.#peerWants(s, e)) {
              probes.push(id);
              if (probes.length > 8) probes.shift();
            }
            continue;
          }
          if (this.#peerWants(s, e)) this.#enqueue(s, e.env, 0);
        }
        for (const id of probes) (s.inv ??= new Map()).set(id, id);
        return;
      }
      case FrType.REQ:
        // Empty REQ asks for the initial inventory, never for a CHECK.
        if (!f.items.length) {
          if (this.o.mode !== 'flood' && this.now() - s.lastSummaryReply >= 2 &&
              !s.ctrl.some(b => b[1] === FrType.SUMMARY && !(b[2] & SF.CHECK))) {
            s.lastSummaryReply = this.now();
            this.#sendSummary(s, false);
          }
          return;
        }
        for (const it of f.items) { const e = this.store.get(it.id); if (e) this.#enqueue(s, e.env, it.have, true); }
        return;
      case FrType.INV: {
        const want = [];
        for (const it of f.items) {
          const id = hex(it.id); s.peerHas.add(id);
          if (this.store.known(it.id) || s.declinedByMe.has(id)) continue;
          if (!this.myTagSet().has(hex(it.gtag)) && !this.#wantsForeign()) continue;
          want.push({ id: it.id, have: this.reasm.get(id)?.mask ?? 0 });
        }
        for (let i = 0; i < want.length; i += 100) this.#ctrl(s, { t: FrType.REQ, items: want.slice(i, i + 100) });
        return;
      }
      case FrType.DATA: return this.#onData(s, f);
      case FrType.ACK:
        for (const id of f.ids) {
          const h = hex(id); s.peerHas.add(h);
          // Cheie de custodie stabilă: id-ul efemer al vecinului (ca recentContacts), nu cheia de conexiune,
          // ca un vecin reconectat să nu fie numărat de două ori.
          const who = s.hello ? hex(s.hello.eph) : s.peer;
          const set = this.custody.get(h) ?? new Set(); set.add(who); this.custody.set(h, set);
          if (s.interestAll && !s.tags.size) this.fwdCount.set(h, (this.fwdCount.get(h) ?? 0) + 1);
          this.hooks.onCustody?.(this, h, s);
        }
        return;
      case FrType.CANCEL:
        for (const id of f.ids) {
          const h = hex(id);
          if (f.reason === CancelReason.DECLINED || f.reason === CancelReason.NO_SPACE) s.declinedByPeer.add(h); else s.peerHas.add(h);
          s.queued.delete(h);
        }
        return;
      case FrType.IDSREQ: {
        const ids = this.#comparable(s, s.lastCutoff ?? Infinity);
        for (let b = 0; b < LIMITS.BUCKETS; b++) {
          if (!(f.mask & (1 << b))) continue;
          const inB = ids.filter((id) => bucketOf(id) === b);
          if (inB.length === 0) this.#ctrl(s, { t: FrType.IDS, bucket: b, last: true, ids: [] });
          for (let i = 0; i < inB.length; i += 64) this.#ctrl(s, { t: FrType.IDS, bucket: b, last: i + 64 >= inB.length, ids: inB.slice(i, i + 64) });
        }
        return;
      }
      case FrType.IDS: {
        const want = [];
        for (const id of f.ids) {
          const h = hex(id); s.peerHas.add(h);
          if (!this.store.known(id) && !s.declinedByMe.has(h)) want.push({ id, have: this.reasm.get(h)?.mask ?? 0 });
        }
        s.idsSeen ??= new Map(); const seen = s.idsSeen.get(f.bucket) ?? new Set(); f.ids.forEach((i) => seen.add(hex(i))); s.idsSeen.set(f.bucket, seen);
        if (f.last) {
          // ce am eu în bucket și peer-ul nu are ⇒ trimit
          for (const id of this.#comparable(s, s.lastCutoff ?? Infinity)) if (bucketOf(id) === f.bucket && !seen.has(hex(id))) this.#enqueue(s, this.store.get(id).env, 0);
          s.idsSeen.delete(f.bucket);
        }
        for (let i = 0; i < want.length; i += 100) this.#ctrl(s, { t: FrType.REQ, items: want.slice(i, i + 100) });
        return;
      }
    }
  }
  #maybeCheck(s) {
    if (!s.pendingCheck || this.#dataPending(s)) return;
    const f = s.pendingCheck; s.pendingCheck = null;
    s.peerCutoff = f.cutoff;
    const ids = this.#comparable(s, f.cutoff); const mine = buildBuckets(ids);
    if (f.buckets.length === 0) {               // treapta 1
      const fp = Buffer.alloc(8); for (const x of mine) for (let i = 0; i < 8; i++) fp[i] ^= x.fp[i];
      const same = f.held === ids.length && fp.equals(f.bloom);
      // Egalitate „finală” doar dacă nimic recent nu mai poate intra în setul comparabil peste pragul cutoff;
      // altfel setul încă crește fără schimbare de epoch, iar periodicul trebuie să continue.
      if (same) { s.checks = 0; if (this.nowS() - this.store.lastChangeS >= 15) s.syncedEpoch = this.store.epoch; }
      this.hooks.onCheck?.(this, s, same ? 0 : -1);
      if (!same && s.checks <= this.o.maxChecks) this.#sendSummary(s, 'full', f.cutoff);
      return;
    }
    const mask = diffBuckets(mine, f.buckets);
    this.hooks.onCheck?.(this, s, mask);
    if (mask && s.checks <= this.o.maxChecks) this.#ctrl(s, { t: FrType.IDSREQ, mask });
  }

  #onData(s, f) {
    const id = hex(f.id); s.activity = true;
    if (this.store.known(f.id)) {
      if (this.o.mode !== 'flood' && !s.cancelledHave?.has(id)) { (s.cancelledHave ??= new Set()).add(id); this.#ctrl(s, { t: FrType.CANCEL, reason: CancelReason.HAVE, ids: [f.id] }); }
      this.stats.dupFrames = (this.stats.dupFrames ?? 0) + 1; return;
    }
    let r = this.reasm.get(id);
    if (!r) {
      if (this.reasmBytes + f.total > this.o.reasmBytes) this.#evictReasm(f.total);
      r = { total: f.total, cnt: f.cnt, mask: 0, buf: Buffer.alloc(f.total), hops: f.hops, at: this.now() };
      this.reasm.set(id, r); this.reasmBytes += f.total;
    }
    if (r.total !== f.total || r.cnt !== f.cnt) return;
    if (r.mask & (1 << f.idx)) { this.stats.dupFrames = (this.stats.dupFrames ?? 0) + 1; return; }
    f.chunk.copy(r.buf, f.idx * LIMITS.FRAG); r.mask |= 1 << f.idx; r.hops = Math.min(r.hops, f.hops); r.at = this.now();
    if (r.mask !== (1 << r.cnt) - 1) return;
    this.reasm.delete(id); this.reasmBytes -= r.total;
    let env; try { env = decodeEnvelope(r.buf); } catch { this.stats.rejected.bad_env = (this.stats.rejected.bad_env ?? 0) + 1; return; }
    if (!env.id.equals(f.id)) { this.stats.rejected.bad_env = (this.stats.rejected.bad_env ?? 0) + 1; return; }
    this.#ingest(env, Math.max(0, r.hops - 1), s);
  }
  #evictReasm(need) {
    const byAge = [...this.reasm].sort((a, b) => a[1].at - b[1].at);
    for (const [id, r] of byAge) { if (this.reasmBytes + need <= this.o.reasmBytes) break; this.reasm.delete(id); this.reasmBytes -= r.total; }
  }

  // ---------------- cozi și programare ----------------
  #ctrl(s, f) {
    // Replace unsent presence in place, keeping handshake order.
    if (f.t === FrType.HELLO) {
      const i = s.ctrl.findIndex(frame => frame[1] === FrType.HELLO);
      if (i >= 0) { s.ctrl[i] = encodeFrame(f); return; }
    }
    s.ctrl.push(encodeFrame(f));
  }
  #enqueue(s, env, skipMask, force = false) {
    const id = hex(env.id);
    if (s.queued.has(id)) {
      // deja în coadă: o cerere explicită (REQ) restrânge fragmentele la cele lipsă, fără a dubla intrarea
      if (force) for (const it of s.data.get(prioOf(env.type))) if (it.id === id) { it.skip = skipMask; it.next = 0; }
      return;
    }
    if (!force && s.peerHas.has(id)) return;
    s.queued.add(id);
    s.data.get(prioOf(env.type)).push({ id, skip: skipMask, next: 0 });
  }
  #announce(env, except) {
    const id = hex(env.id);
    for (const s of this.sessions.values()) {
      if (s === except || !s.gotSummary && this.o.mode !== 'flood') continue;
      if (s.peerHas.has(id)) continue;
      const e = this.store.get(env.id);
      if (this.o.mode === 'flood') { this.#enqueue(s, env, 0); continue; }
      if (!this.#peerWants(s, e)) continue;
      // Destinatar final (tag-ul grupului în interesul lui) și clasă urgentă: trimitere directă, fără runda INV→REQ.
      if (s.tags.has(hex(env.gtag)) && prioOf(env.type) >= 3) { this.#enqueue(s, env, 0); continue; }
      // INV mic în loc de push: dacă mai mulți vecini au deja evenimentul, cererea vine doar de la cei care îl vor.
      (s.inv ??= new Map()).set(env.slot ? hex(env.slot) : id, id);
    }
  }
  // Memoizat pe epoch-ul stocării: ordinea e stabilă (prioritate + recvAt) între modificări.
  #byPrio() {
    if (this._byPrioCache?.epoch !== this.store.epoch) {
      this._byPrioCache = { epoch: this.store.epoch, list: [...this.store.events.values()].sort((a, b) => prioOf(b.env.type) - prioOf(a.env.type) || a.recvAt - b.recvAt) };
    }
    return this._byPrioCache.list;
  }
  #dataPending(s) { for (const q of s.data.values()) if (q.length) return true; return false; }
  #queuedTotal() { let n = 0; for (const s of this.sessions.values()) for (const q of s.data.values()) n += q.length; return n; }

  pull(peer, budget) {
    const s = this.sessions.get(peer); if (!s) return [];
    const out = []; let used = 0;
    const emit = (buf, isData, t) => {
      const frames = buf.length > s.mtu ? this.#segment(s, buf) : [buf];
      const len = frames.reduce((a, b) => a + b.length, 0);
      if (used + len > budget) return false;
      out.push(...frames); used += len; this.stats.txBytes += len; this.stats.tx[t] = (this.stats.tx[t] ?? 0) + len;
      if (isData) { this.stats.dataTx += len; s.activity = true; } else this.stats.ctrlTx += len;
      this.hooks.onTx?.(this, s, len, isData);
      return true;
    };
    // Keep unsent segments in order. An entire inventory can exceed one BLE
    // batch, even though each segment fits. Never restart its sequence.
    const drainControl = () => {
      while (s.ctrl.length) {
        const first = s.ctrl[0];
        if (first.length > s.mtu) {
          s.ctrl.splice(0, 1, ...this.#segment(s, first));
          continue;
        }
        if (!emit(first, false, first[1])) return false;
        s.ctrl.shift();
      }
      return true;
    };
    // 4-byte header, 16 bytes per ID, receiver accepts up to 64 segments.
    const ackLimit = Math.min(255, Math.floor((64 * (s.mtu - SEG_OVERHEAD) - 4) / 16));
    if (s.acks.length) { const ids = s.acks.splice(0, ackLimit); this.#ctrl(s, { t: FrType.ACK, kind: 1, ids }); }
    if (!drainControl()) return out;
    // Keep replaceable state mutable until the first frame fits the link.
    if (s.inv?.size) {
      const items = [], keys = [];
      const now = this.nowS();
      for (const [key, id] of s.inv) {
        const e = this.store.get(id);
        if (!e || expiresAt(e.env) < now || s.peerHas.has(id) || s.declinedByPeer.has(id)) {
          s.inv.delete(key);
          continue;
        }
        keys.push(key);
        items.push({ id: e.env.id, gtag: e.env.gtag, type: e.env.type });
        if (items.length === 100) break;
      }
      if (items.length) {
        const frame = encodeFrame({ t: FrType.INV, items });
        if (used + Math.min(frame.length, s.mtu) > budget) return out;
        for (const key of keys) s.inv.delete(key);
        s.ctrl.push(frame);
        if (!drainControl()) return out;
      }
    }
    // DRR peste clase de prioritate. Poziția în rundă (s.rr, s.turn) se păstrează între apeluri pull:
    // altfel, cu buget mic per apel, clasele de prioritate mare ar consuma mereu tot și pozițiile ar fi înfometate.
    let idle = 0;
    while (idle < CLASSES.length) {
      const c = CLASSES[s.rr]; const q = s.data.get(c);
      if (!s.turn) {
        if (!q.length) { s.deficit[c] = 0; s.rr = (s.rr + 1) % CLASSES.length; idle++; continue; }
        s.deficit[c] += WEIGHT[c] * (LIMITS.FRAG + 32); s.turn = true;
      }
      let sent = false;
      while (q.length) {
        const it = q[0]; const e = this.store.get(it.id);
        if (!e || expiresAt(e.env) < this.nowS() || !s.queued.has(it.id) || s.peerHas.has(it.id)) { q.shift(); s.queued.delete(it.id); continue; }
        const cnt = fragmentCount(e.raw.length);
        while (it.next < cnt && (it.skip & (1 << it.next))) it.next++;
        if (it.next >= cnt) { q.shift(); s.queued.delete(it.id); continue; }
        const fr = encodeFrame(fragment(e.env.id, e.raw, e.hops, ~(1 << it.next) & 0xffff)[0]);
        if (fr.length > s.deficit[c]) break;
        if (!emit(fr, true, FrType.DATA)) return out;     // bugetul s-a terminat: tura clasei c continuă la următorul pull
        s.deficit[c] -= fr.length; it.next++; sent = true;
        this.hooks.onFragSent?.(this, s, it.id);
      }
      if (!q.length) s.deficit[c] = 0;
      s.turn = false; s.rr = (s.rr + 1) % CLASSES.length;
      idle = sent ? 0 : idle + 1;
    }
    // coada de date s-a golit: verificare exactă (o dată pe rundă), cu limită anti-buclă
    if (this.o.mode !== 'flood' && s.gotSummary && !s.checkSent) {
      this.#sendSummary(s, true);
      if (!drainControl()) return out;
    }
    this.#maybeCheck(s);
    return out;
  }
  #segment(s, buf) {
    const n = s.mtu - SEG_OVERHEAD; const cnt = Math.ceil(buf.length / n); const seq = (s.segSeq = (s.segSeq + 1) & 0xffff);
    const out = []; for (let i = 0; i < cnt; i++) out.push(encodeFrame({ t: FrType.SEG, seq, idx: i, cnt, bytes: buf.subarray(i * n, (i + 1) * n) }));
    return out;
  }

  // ---------------- timp ----------------
  tick() {
    const now = this.now();
    for (const [gid, q] of this.pendingRcpt) if (now - q.since >= this.o.rcptBatchS) this.#flushRcpt(gid);
    // A suspended phone may skip every exact minute boundary.
    const minute = Math.floor(now / 60);
    if (this._lastSweep !== minute) {
      this._lastSweep = minute; this.store.sweep(this.nowS());
      // Curăță tombstone-urile de anulare SOS expirate (altfel KV creșteau nelimitat).
      const nowS = this.nowS();
      for (const [k] of this.store.kv) if (k.startsWith('sosc:')) { const exp = this.store.getJSON(k); if (typeof exp === 'number' && exp < nowS) this.store.delKV(k); }
    }
    if (now - this.ephSince > 900 && this.sessions.size === 0) { this.eph = this.rng(8); this.ephSince = now; }
    for (const s of this.sessions.values()) {
      // A filtered peer needs fresh daily tags even on a continuous link.
      const day = C.dayOf(this.nowS());
      if (!this.#wantsForeign() && s.advertisedDay !== day) this.#sendSummary(s, false);
      const stale = s.gotSummary && !s.interestAll && s.receivedDay !== day;
      if (stale && s.requestDay !== day) {
        s.requestDay = day;
        s.summaryDue = now + 2;
        s.summaryDelay = 2;
      }
      if (this.o.mode !== 'flood' && (!s.gotSummary || stale) && now >= s.summaryDue) {
        if (!s.ctrl.some(b => b[1] === FrType.REQ && b[2] === 0)) {
          this.#ctrl(s, { t: FrType.REQ, items: [] });
        }
        s.summaryDelay = Math.min(30, s.summaryDelay * 2);
        s.summaryDue = now + s.summaryDelay;
      }
      if (now - s.lastHello >= this.o.helloEveryS) this.#sendHello(s);
      // Reverificare după schimb de date; periodic DOAR dacă stocarea a divergat de la ultima egalitate
      // confirmată SAU există evenimente recente (sub 15 s) care pot deveni comparabile peste pragul cutoff.
      // Un link inactiv cu stocări identice și fără evenimente recente nu mai trimite CHECK la 30 s.
      if (s.checkSent && !this.#dataPending(s)) {
        const diverged = this.store.epoch !== s.syncedEpoch;
        const recent = this.nowS() - this.store.lastChangeS < 15;
        const sinceCheck = now - (s.lastCheckAt ?? -1e9);
        const elapsed = sinceCheck < 0 ? Infinity : sinceCheck; // un ceas dat înapoi înseamnă „a trecut timp”
        if (s.activity || ((diverged || recent) && elapsed >= 30) || elapsed >= 120) {
          s.activity = false; s.checkSent = false;
        }
      }
    }
    for (const [id, t] of this.recentContacts) if (now - t > 600) this.recentContacts.delete(id);
    this.#updateRole();
  }
  #contactCount() { return this.recentContacts.size + this.sessions.size; }
  #stableS() { const up = [...this.sessions.values()].map((s) => this.now() - s.up).sort((a, b) => a - b); return up.length ? up[Math.floor(up.length / 2)] : 0; }
  selfScore() {
    return scoreOf({ battery: this.env.battery, storeFree: Math.round(100 * (1 - this.store.bytes / this.store.maxBytes)), load: this.#queuedTotal(), contacts: this.#contactCount(), stableS: this.#stableS() });
  }
  #updateRole() {
    if (this.o.mode !== 'cluster') return;
    // A suspended phone can leave the link up. Keep its session for resumption.
    const cutoff = this.now() - 3 * this.o.helloEveryS;
    const peers = [...this.sessions.values()].filter((s) => s.hello && s.lastHelloRx > cutoff).map((s) => ({ eph: s.hello.eph, score: scoreOf(s.hello), role: s.hello.role, battery: s.hello.battery }));
    const r = decideRole({ self: { eph: this.eph, score: this.selfScore(), battery: this.env.battery }, peers, current: this.role, since: this.roleSince, now: this.now() });
    if (r !== this.role) {
      const before = this.#wantsForeign();
      this.role = r; this.roleSince = this.now(); this.stats.roleChanges++;
      this.hooks.onRole?.(this, r);
      for (const s of this.sessions.values()) { this.#sendHello(s); if (before !== this.#wantsForeign()) { s.checkSent = false; s.checks = 0; this.#sendSummary(s, false); } }
    }
  }
}
