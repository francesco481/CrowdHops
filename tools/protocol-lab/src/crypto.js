// Strat criptografic v1. Primitive: Ed25519, X25519, HKDF-SHA256, HMAC-SHA256, AES-256-GCM (node:crypto).
// Nu este un protocol nou de schimb de chei: grupul are o cheie simetrică de epocă distribuită offline (QR),
// iar rotația împachetează noua cheie pentru fiecare membru rămas cu X25519+HKDF+AES-GCM (model HPKE Base).
import crypto from 'node:crypto';
import { EvType, EvFlag, encodeEnvelopeHeader, decodeEnvelope, expiresAt, LIMITS } from './codec.js';

const enc = new TextEncoder();
export const L = (s) => Buffer.from(enc.encode(s));
const ZERO_NONCE = Buffer.alloc(12);
export const DAY = 86400;

export class CryptoError extends Error {
  constructor(code, msg) { super(`${code}: ${msg ?? ''}`); this.code = code; }
}

export const sha256 = (...b) => crypto.createHash('sha256').update(Buffer.concat(b)).digest();
export const hmac = (k, ...b) => crypto.createHmac('sha256', k).update(Buffer.concat(b)).digest();
export const hkdf = (ikm, salt, info, len = 32) => Buffer.from(crypto.hkdfSync('sha256', ikm, salt, info, len));
const u32 = (v) => { const b = Buffer.alloc(4); b.writeUInt32BE(v >>> 0); return b; };

// ---------- chei brute <-> KeyObject ----------
const ED_SPKI = Buffer.from('302a300506032b6570032100', 'hex');
const ED_PKCS8 = Buffer.from('302e020100300506032b657004220420', 'hex');
const X_SPKI = Buffer.from('302a300506032b656e032100', 'hex');
const X_PKCS8 = Buffer.from('302e020100300506032b656e04220420', 'hex');
const pub = (prefix, raw) => crypto.createPublicKey({ key: Buffer.concat([prefix, raw]), format: 'der', type: 'spki' });
const priv = (prefix, raw) => crypto.createPrivateKey({ key: Buffer.concat([prefix, raw]), format: 'der', type: 'pkcs8' });
const rawPub = (k) => k.export({ format: 'der', type: 'spki' }).subarray(-32);
const rawPriv = (k) => k.export({ format: 'der', type: 'pkcs8' }).subarray(-32);

export function newIdentity(seed /* 32 B opțional, doar pentru vectori de test */) {
  const sPriv = seed ? priv(ED_PKCS8, hkdf(seed, L('id'), L('ed25519'))) : crypto.generateKeyPairSync('ed25519').privateKey;
  const dPriv = seed ? priv(X_PKCS8, hkdf(seed, L('id'), L('x25519'))) : crypto.generateKeyPairSync('x25519').privateKey;
  const signPub = rawPub(crypto.createPublicKey(sPriv)), dhPub = rawPub(crypto.createPublicKey(dPriv));
  return { signPriv: sPriv, dhPriv: dPriv, signPub, dhPub, memberId: memberIdOf(signPub) };
}
export const memberIdOf = (signPub) => sha256(L('CHv1 member'), signPub).subarray(0, 8);
export const exportIdentitySecret = (id) => Buffer.concat([rawPriv(id.signPriv), rawPriv(id.dhPriv)]);
export function importIdentitySecret(b) {
  const sPriv = priv(ED_PKCS8, b.subarray(0, 32)), dPriv = priv(X_PKCS8, b.subarray(32, 64));
  const signPub = rawPub(crypto.createPublicKey(sPriv)), dhPub = rawPub(crypto.createPublicKey(dPriv));
  return { signPriv: sPriv, dhPriv: dPriv, signPub, dhPub, memberId: memberIdOf(signPub) };
}
export const sign = (id, msg) => crypto.sign(null, msg, id.signPriv);
export const verify = (signPub, msg, sig) => { try { return crypto.verify(null, msg, pub(ED_SPKI, signPub), sig); } catch { return false; } };

// ---------- derivări din cheia de epocă ----------
export const dayOf = (unixS) => Math.floor(unixS / DAY);
export const groupTag = (epochKey, day) => hmac(epochKey, L('CHv1 tag'), u32(day)).subarray(0, 8);
export const slotOf = (epochKey, memberId, day, type = EvType.POS) =>
  hmac(epochKey, L('CHv1 slot'), memberId, u32(day), type === EvType.POS ? Buffer.alloc(0) : Buffer.from([type])).subarray(0, 8);
const eventKey = (epochKey, id) => hkdf(epochKey, id, L('CHv1 evt'));
const sigInput = (header, senderId, body) => Buffer.concat([L('CHv1 sig'), header, senderId, body]);

function gcmSeal(key, aad, pt) {
  const c = crypto.createCipheriv('aes-256-gcm', key, ZERO_NONCE); c.setAAD(aad);
  return Buffer.concat([c.update(pt), c.final(), c.getAuthTag()]);
}
function gcmOpen(key, aad, ct) {
  if (ct.length < 16) throw new CryptoError('BAD_AUTH', 'ct scurt');
  const d = crypto.createDecipheriv('aes-256-gcm', key, ZERO_NONCE); d.setAAD(aad); d.setAuthTag(ct.subarray(-16));
  try { return Buffer.concat([d.update(ct.subarray(0, -16)), d.final()]); } catch { throw new CryptoError('BAD_AUTH', 'GCM'); }
}

// ---------- Grup ----------
// group = { gid, admin: signPub, epochs: Map<epoch,{key,start}>, cur, members: Map<hex(memberId),{signPub,dhPub,revokedAt}> }
export function newGroup(adminId, now, rnd = crypto.randomBytes) {
  const g = { gid: rnd(16), admin: adminId.signPub, epochs: new Map(), cur: 1, members: new Map() };
  g.epochs.set(1, { key: rnd(32), start: now });
  addMember(g, adminId);
  return g;
}
export function addMember(g, id) {
  g.members.set(id.memberId.toString('hex'), { signPub: Buffer.from(id.signPub), dhPub: Buffer.from(id.dhPub), revokedAt: null });
}
export const curKey = (g) => g.epochs.get(g.cur).key;

// Invitație QR: semnată de admin. Conține cheia epocii curente ⇒ QR-ul e secret (afișat doar față în față).
export function makeInvite(g, adminId) {
  const parts = [g.gid, u32(g.cur), curKey(g), u32(g.epochs.get(g.cur).start), g.admin, Buffer.from([g.members.size])];
  for (const [hex, m] of g.members) parts.push(Buffer.from(hex, 'hex'), m.signPub, m.dhPub);
  const body = Buffer.concat(parts);
  return Buffer.concat([body, sign(adminId, Buffer.concat([L('CHv1 invite'), body]))]);
}
export function acceptInvite(blob, expectedAdminPub) {
  const body = blob.subarray(0, -64), sig = blob.subarray(-64);
  const admin = body.subarray(56, 88);
  if (expectedAdminPub && !admin.equals(expectedAdminPub)) throw new CryptoError('BAD_INVITE', 'admin neașteptat');
  if (!verify(admin, Buffer.concat([L('CHv1 invite'), body]), sig)) throw new CryptoError('BAD_INVITE', 'semnătură');
  const g = { gid: Buffer.from(body.subarray(0, 16)), admin: Buffer.from(admin), epochs: new Map(), cur: body.readUInt32BE(16), members: new Map() };
  g.epochs.set(g.cur, { key: Buffer.from(body.subarray(20, 52)), start: body.readUInt32BE(52) });
  const n = body[88]; let o = 89;
  for (let i = 0; i < n; i++) {
    g.members.set(body.subarray(o, o + 8).toString('hex'), { signPub: Buffer.from(body.subarray(o + 8, o + 40)), dhPub: Buffer.from(body.subarray(o + 40, o + 72)), revokedAt: null });
    o += 72;
  }
  return g;
}

// ---------- Sigilare / deschidere eveniment ----------
export function sealEvent({ g, me, type, body, created, ttlMin, seq = 0, id = crypto.randomBytes(16), epoch = g.cur }) {
  if (g.open) body = Buffer.concat([me.signPub, body]); // cameră deschisă: cheia publică a expeditorului în textul cifrat
  const key = g.epochs.get(epoch).key; const day = dayOf(created);
  const replaceable = type === EvType.POS || type === EvType.PRESENCE;
  const e = {
    type, flags: replaceable ? EvFlag.REPLACEABLE : 0, id, gtag: groupTag(key, day), created, ttlMin,
    slot: replaceable ? slotOf(key, me.memberId, day, type) : null, seq,
    ctLen: 8 + 64 + body.length + 16,
  };
  if (e.ctLen > LIMITS.MAX_CT) throw new CryptoError('TOO_BIG', `${e.ctLen}`);
  const header = encodeEnvelopeHeader(e);
  const sig = sign(me, sigInput(header, me.memberId, body));
  const ct = gcmSeal(eventKey(key, id), header, Buffer.concat([me.memberId, sig, body]));
  return Buffer.concat([header, ct]);
}

// keyring: listă de grupuri la care am acces. Returnează { g, epoch, senderId, body, env }.
export function openEvent(envBytes, groups, now) {
  const env = typeof envBytes.header === 'object' && envBytes.ct ? envBytes : decodeEnvelope(envBytes);
  if (expiresAt(env) < now) throw new CryptoError('EXPIRED');
  const day = dayOf(env.created);
  for (const g of groups) {
    for (const [epoch, ep] of g.epochs) {
      if (!groupTag(ep.key, day).equals(env.gtag)) continue;
      const pt = gcmOpen(eventKey(ep.key, env.id), env.header, env.ct);
      if (pt.length < 72) throw new CryptoError('BAD_FORMAT');
      const senderId = pt.subarray(0, 8), sig = pt.subarray(8, 72); let body = pt.subarray(72);
      let m = g.members.get(senderId.toString('hex'));
      if (g.open) {
        if (body.length < 32 || !memberIdOf(body.subarray(0, 32)).equals(senderId)) throw new CryptoError('BAD_FORMAT');
        m ??= { signPub: body.subarray(0, 32), revokedAt: null };
      }
      if (!m) throw new CryptoError('UNKNOWN_SENDER');
      if (!verify(m.signPub, sigInput(env.header, senderId, body), sig)) throw new CryptoError('BAD_SIG');
      if (g.open) body = body.subarray(32);
      if (env.slot && !slotOf(ep.key, senderId, day, env.type).equals(env.slot)) throw new CryptoError('BAD_SLOT');
      if (m.revokedAt !== null && env.created >= m.revokedAt) throw new CryptoError('REVOKED', 'expeditor revocat');
      // Un membru care nu a primit încă KEYROT scrie legitim cu epoca veche: nu respingem (blocaj offline),
      // dar marcăm. Confidențialitatea față de un revocat se pierde pentru aceste evenimente (limită documentată).
      const next = g.epochs.get(epoch + 1);
      const staleEpoch = !!next && env.created >= next.start + ROTATION_GRACE_S;
      return { g, epoch, staleEpoch, senderId: Buffer.from(senderId), body: Buffer.from(body), env };
    }
  }
  throw new CryptoError('NO_KEY');
}
export const ROTATION_GRACE_S = 300;

// ---------- Rotație după revocare ----------
// Corp KEYROT: newEpoch u32 | start u32 | nRevoked u8 | (memberId 8 | revokedAt u32)* | nWrap u8 | (memberId 8 | ephPub 32 | wrapped 48)*
export function buildKeyRotation(g, adminId, revokeIds, now, rnd = crypto.randomBytes) {
  const newEpoch = g.cur + 1, newKey = rnd(32);
  const revoked = revokeIds.map((m) => m.toString('hex'));
  const parts = [u32(newEpoch), u32(now), Buffer.from([revoked.length])];
  for (const hex of revoked) parts.push(Buffer.from(hex, 'hex'), u32(now));
  const keep = [...g.members].filter(([hex, m]) => !revoked.includes(hex) && m.revokedAt === null);
  parts.push(Buffer.from([keep.length]));
  for (const [hex, m] of keep) {
    const eph = crypto.generateKeyPairSync('x25519');
    const ephPub = rawPub(eph.publicKey);
    const shared = crypto.diffieHellman({ privateKey: eph.privateKey, publicKey: pub(X_SPKI, m.dhPub) });
    const kek = hkdf(shared, Buffer.concat([ephPub, m.dhPub]), Buffer.concat([L('CHv1 wrap'), g.gid, u32(newEpoch)]));
    parts.push(Buffer.from(hex, 'hex'), ephPub, gcmSeal(kek, Buffer.concat([g.gid, u32(newEpoch), Buffer.from(hex, 'hex')]), newKey));
  }
  return { body: Buffer.concat(parts), newEpoch, newKey };
}
export function applyKeyRotation(g, me, opened) {
  if (!g.members.get(opened.senderId.toString('hex'))?.signPub.equals(g.admin)) throw new CryptoError('NOT_ADMIN');
  const b = opened.body; const newEpoch = b.readUInt32BE(0), start = b.readUInt32BE(4);
  if (newEpoch <= g.cur) return false; // reluare sau rotație veche
  let o = 8; const nr = b[o++];
  for (let i = 0; i < nr; i++) {
    const m = g.members.get(b.subarray(o, o + 8).toString('hex'));
    if (m) m.revokedAt = b.readUInt32BE(o + 8);
    o += 12;
  }
  const nw = b[o++]; let got = null;
  for (let i = 0; i < nw; i++) {
    const mid = b.subarray(o, o + 8), ephPub = b.subarray(o + 8, o + 40), wrapped = b.subarray(o + 40, o + 88); o += 88;
    if (!mid.equals(me.memberId)) continue;
    const shared = crypto.diffieHellman({ privateKey: me.dhPriv, publicKey: pub(X_SPKI, ephPub) });
    const kek = hkdf(shared, Buffer.concat([ephPub, me.dhPub]), Buffer.concat([L('CHv1 wrap'), g.gid, u32(newEpoch)]));
    got = gcmOpen(kek, Buffer.concat([g.gid, u32(newEpoch), mid]), wrapped);
  }
  if (!got) { g.selfRevoked = true; return false; }
  g.epochs.set(newEpoch, { key: got, start }); g.cur = newEpoch;
  return true;
}

// ---------- roster (tip 7): adminul propagă membrii adăugați offline ----------
// Corp: n u8 | (memberId 8 | signPub 32 | dhPub 32)*. Acceptat doar de la admin; nu anulează revocări.
export function rosterBody(g) {
  const parts = [Buffer.from([g.members.size])];
  for (const [hex, m] of g.members) parts.push(Buffer.from(hex, 'hex'), m.signPub, m.dhPub);
  return Buffer.concat(parts);
}
export function applyRoster(g, opened) {
  if (!g.members.get(opened.senderId.toString('hex'))?.signPub.equals(g.admin)) throw new CryptoError('NOT_ADMIN');
  const b = opened.body; let added = 0;
  for (let i = 0, o = 1; i < b[0]; i++, o += 72) {
    const mid = b.subarray(o, o + 8), sp = b.subarray(o + 8, o + 40), dp = b.subarray(o + 40, o + 72);
    if (!memberIdOf(sp).equals(mid)) continue;                     // ID incoerent cu cheia
    const k = mid.toString('hex'); if (g.members.has(k)) continue;
    g.members.set(k, { signPub: Buffer.from(sp), dhPub: Buffer.from(dp), revokedAt: null }); added++;
  }
  return added;
}

// ---------- corpuri de aplicație ----------
export const MAX_TEXT_CHARS = 280, MAX_TEXT_BYTES = 1024;
export function msgBody(text) {
  if ([...text].length > MAX_TEXT_CHARS) throw new CryptoError('TOO_LONG', 'peste 280 caractere');
  const b = L(text); if (b.length > MAX_TEXT_BYTES) throw new CryptoError('TOO_LONG', 'peste 1024 B');
  return b;
}
// Poziție sintetică: lat/lon în 1e-7 grade (i32), precizie m (u16). Testele folosesc doar coordonate inventate.
export function posBody(lat, lon, acc) {
  const b = Buffer.alloc(10); b.writeInt32BE(Math.round(lat * 1e7)); b.writeInt32BE(Math.round(lon * 1e7), 4); b.writeUInt16BE(acc, 8); return b;
}
export const parsePos = (b) => ({ lat: b.readInt32BE(0) / 1e7, lon: b.readInt32BE(4) / 1e7, acc: b.readUInt16BE(8) });
export const idsBody = (ids) => Buffer.concat([Buffer.from([ids.length]), ...ids]);
export function parseIds(b) { const n = b[0]; const out = []; for (let i = 0; i < n; i++) out.push(Buffer.from(b.subarray(1 + i * 16, 17 + i * 16))); return out; }
