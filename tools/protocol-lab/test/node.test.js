import test from 'node:test';
import assert from 'node:assert/strict';
import { World, T0, mulberry32 } from '../src/sim/sim.js';
import { buildSix, CL1, CL2, TEXT_M } from '../src/sim/six.js';
import * as C from '../src/crypto.js';
import { FrType, EvType, decodeFrame, encodeFrame } from '../src/codec.js';

function pair(opts = {}) {
  const w = new World({ seed: 3, opts });
  const A = C.newIdentity(Buffer.alloc(32, 1)), F = C.newIdentity(Buffer.alloc(32, 2));
  const g = C.newGroup(A, T0); C.addMember(g, F); const inv = C.makeInvite(g, A);
  w.addNode('A', { me: A, groups: [C.acceptInvite(inv)], cluster: 1 });
  w.addNode('F', { me: F, groups: [C.acceptInvite(inv)], cluster: 1 });
  return { w, gid: g.gid.toString('hex'), A, F, a: () => w.node('A'), f: () => w.node('F') };
}

test('mesaj: o singură afișare la reconectări repetate și după restartul receptorului', () => {
  const { w, gid, f, a } = pair();
  const id = a().sendMessage(gid, 'm1');
  w.link('A', 'F'); w.runUntil(5);
  w.unlink('A', 'F'); w.restart('F'); w.link('A', 'F'); w.runUntil(10);
  w.restart('A'); w.link('A', 'F'); w.runUntil(15);
  assert.equal(f().messages().filter((m) => m.id === id).length, 1);
  assert.equal(w.m.dupDisplay, 0);
  assert.deepEqual(a().status(id).receipts, [f().me.memberId.toString('hex')]);
});

test('stare: salvat local → custodie → confirmare autentificată (fără „livrat” pe baza ACK-ului de transport)', () => {
  const { w, gid, a } = pair();
  const id = a().sendMessage(gid, 'm2');
  assert.deepEqual(a().status(id), { saved: true, custody: 0, receipts: [] });
  w.link('A', 'F'); w.runUntil(1);
  const st = a().status(id);
  assert.equal(st.custody, 1); assert.equal(st.receipts.length, 0, 'confirmarea vine abia după lotul de 10 s');
  w.runUntil(15); assert.equal(a().status(id).receipts.length, 1);
});

test('poziții: ceas decalat > +2 min respins; ordine inversă nu înlocuiește; marcaj „veche” după 30 min', () => {
  const { w, gid, a, f } = pair();
  const g = a().groups.get(gid);
  // poziție din „viitor” (ceasul expeditorului +5 min)
  const fut = C.sealEvent({ g, me: a().me, type: EvType.POS, body: C.posBody(1, 1, 1), created: w.nowS?.() ?? Math.floor(w.now()) + 300, ttlMin: 30, seq: 9e8 });
  a().store.put((await_decode(fut)), { now: Math.floor(w.now()), origin: true, hops: 8 });
  w.link('A', 'F'); w.runUntil(3);
  assert.equal(f().position(gid, a().me.memberId.toString('hex')), null);
  assert.ok(f().stats.rejected.future >= 1);
  w.unlink('A', 'F'); a().store.delete(await_decode(fut).id);
  // P_nou ajunge înaintea lui P_vechi (prin rute diferite): simulăm livrând direct în ordine inversă
  const t = Math.floor(w.now());
  const pOld = C.sealEvent({ g, me: a().me, type: EvType.POS, body: C.posBody(1, 1, 1), created: t, ttlMin: 30, seq: t });
  const pNew = C.sealEvent({ g, me: a().me, type: EvType.POS, body: C.posBody(2, 2, 2), created: t + 1, ttlMin: 30, seq: t + 1 });
  inject(w, 'F', pNew); inject(w, 'F', pOld);
  const p = f().position(gid, a().me.memberId.toString('hex'));
  assert.equal(p.lat, 2); assert.equal(w.m.posReversal, 0);
  w.runUntil(w.t + 1900); assert.equal(f().position(gid, a().me.memberId.toString('hex')).stale, true);
});

test('Ghost Mode: oprește publicarea și șterge pozițiile proprii netransmise', () => {
  const { w, gid, a, f } = pair();
  const p = a().sendPosition(gid, 1, 1);
  a().setGhost(true);
  assert.equal(a().sendPosition(gid, 2, 2), null);
  assert.ok(!a().store.has(p));
  w.link('A', 'F'); w.runUntil(5);
  assert.equal(f().position(gid, a().me.memberId.toString('hex')), null);
  w.restart('A'); assert.equal(a().ghost, true, 'persistă după restart');
});

test('SOS: anularea primită înaintea alertei câștigă; alerta veche nu reactivează', () => {
  const { w, gid, a, f } = pair();
  const sos = a().sendSos(gid);
  const cancelId = a().cancelSos(gid, sos);
  inject(w, 'F', a().store.get(cancelId).raw);   // anularea ajunge prima
  inject(w, 'F', a().store.get(sos).raw);
  assert.deepEqual(f().activeSos(), []);
  w.restart('F'); inject(w, 'F', a().store.get(sos).raw); assert.deepEqual(f().activeSos(), []);
});

test('verificarea exactă recuperează un eveniment ascuns de un fals pozitiv Bloom', () => {
  const { w, gid, a, f } = pair();
  const id = a().sendMessage(gid, 'ascuns');
  // F „pretinde” prin Bloom că are tot (filtru plin de 1): faza Bloom nu trimite nimic
  const orig = f().pull.bind(f());
  f().pull = (peer, b) => orig(peer, b).map((buf) => { const fr = decodeFrame(buf); if (fr.t === FrType.SUMMARY && !(fr.flags & 4)) { fr.bloom = Buffer.alloc(Math.max(8, fr.bloom.length), 0xff); fr.k = 7; fr.flags |= 2; return encodeFrame(fr); } return buf; });
  let mismatch = 0; a().hooks.onCheck = (_, __, m) => { if (m) mismatch++; }; f().hooks.onCheck = (_, __, m) => { if (m) mismatch++; };
  w.link('A', 'F'); w.runUntil(40); // verificarea exactă acoperă evenimentele mai vechi de 10 s
  assert.ok(mismatch >= 1, 'amprenta a detectat diferența');
  assert.equal(f().messages().filter((m) => m.id === id).length, 1);
});

test('releu care modifică ciphertext-ul: F respinge fără să blocheze ID-ul; copia autentică trece apoi', () => {
  const { w, ids, g1 } = buildSix({ mode: 'cluster' });
  w.setLinks([...CL1, ...CL2]); w.runUntil(2);
  const id = w.node('A').sendMessage(g1, TEXT_M); w.runUntil(10);
  // D devine rău-intenționat: alterează un octet din fiecare DATA spre F
  const D = w.node('D'); const orig = D.pull.bind(D);
  D.pull = (peer, b) => orig(peer, b).map((buf) => { if (peer === 'F' && buf[1] === FrType.DATA) { const x = Buffer.from(buf); x[x.length - 1] ^= 1; return x; } return buf; });
  w.setLinks([...CL1, ['D', 'F'], ['C', 'D']]); w.runUntil(25);
  assert.equal(w.node('F').messages().length, 0);
  assert.ok((w.node('F').stats.rejected.BAD_AUTH ?? 0) >= 1);
  assert.ok(!w.node('F').store.known(id), 'nicio piatră funerară pentru copia invalidă');
  D.pull = orig; w.setLinks([['E', 'F'], ['C', 'E']]); w.runUntil(45);
  assert.equal(w.node('F').messages().filter((m) => m.id === id).length, 1);
});

test('prioritate: SOS creat după 40 de mesaje ajunge înaintea majorității; pozițiile nu sunt înfometate', () => {
  const { w, gid, a, f } = pair();
  w.bpsOverride.set(w.key('A', 'F'), 1500);
  const msgs = []; for (let i = 0; i < 40; i++) msgs.push(a().sendMessage(gid, 'x'.repeat(200) + i));
  const pos = a().sendPosition(gid, 5, 5); const sos = a().sendSos(gid);
  const order = []; f().hooks.onDisplay = (_, ev) => order.push(ev.id);
  w.link('A', 'F'); w.runUntil(60);
  const iS = order.indexOf(sos), iP = order.indexOf(pos);
  assert.ok(iS >= 0 && iS < 5, `SOS pe poziția ${iS}`);
  assert.ok(iP >= 0 && iP < 40, `poziția pe ${iP} din ${order.length} (nu ultima)`);
});

test('fuzz la nivel de nod: 5k cadre aleatoare/mutate nu opresc nodul', () => {
  const { w, gid, a, f } = pair(); a().sendMessage(gid, 'ok'); w.link('A', 'F');
  const rnd = mulberry32(9); const real = [];
  const orig = a().pull.bind(a()); a().pull = (p, b) => { const o = orig(p, b); real.push(...o); return o; };
  w.runUntil(3);
  for (let i = 0; i < 5000; i++) {
    const base = Buffer.from(real[i % real.length]); base[Math.floor(rnd() * base.length)] = Math.floor(rnd() * 256);
    f().receive('A', i % 3 ? base : base.subarray(0, Math.floor(rnd() * base.length)));
  }
  w.runUntil(8);
  assert.equal(f().messages().length, 1);
});

// --- utilitare ---
import { decodeEnvelope } from '../src/codec.js';
function await_decode(raw) { return decodeEnvelope(raw); }
function inject(w, to, raw) {
  // livrează un plic întreg printr-o sesiune temporară, ca de la un releu „X”
  const n = w.node(to); n.linkUp('X');
  const env = decodeEnvelope(raw);
  for (const fr of (awaitFrag(env, raw))) n.receive('X', fr);
  n.linkDown('X');
}
import { fragment } from '../src/codec.js';
function awaitFrag(env, raw) { return fragment(env.id, raw, 8).map(encodeFrame); }

test('ROSTER: membru asociat offline ulterior e acceptat de ceilalți abia după rosterul semnat de admin', () => {
  const w = new World({ seed: 5 });
  const A = C.newIdentity(Buffer.alloc(32, 1)), F = C.newIdentity(Buffer.alloc(32, 2)), B = C.newIdentity(Buffer.alloc(32, 3));
  const g = C.newGroup(A, T0); C.addMember(g, F); const inv = C.makeInvite(g, A);
  w.addNode('A', { me: A, groups: [C.acceptInvite(inv)], cluster: 1 });
  w.addNode('F', { me: F, groups: [C.acceptInvite(inv)], cluster: 1 });
  const gid = g.gid.toString('hex');
  w.node('A').addMemberAndAnnounce(gid, B);                      // A scanează QR-ul lui B
  const invB = C.makeInvite(w.node('A').groups.get(gid), A);      // B scanează invitația lui A
  w.addNode('B', { me: B, groups: [C.acceptInvite(invB, A.signPub)], cluster: 1 });
  const early = w.node('B').sendMessage(gid, 'de la B');
  w.link('B', 'F'); w.runUntil(5);
  assert.equal(w.node('F').messages().length, 0, 'fără roster F respinge expeditorul necunoscut');
  assert.ok(w.node('F').stats.rejected.UNKNOWN_SENDER >= 1);
  w.link('A', 'F'); w.runUntil(80);                               // rosterul ajunge; B e re-oferit la reverificare
  assert.equal(w.node('F').messages().filter((m) => m.id === early).length, 1);
});
