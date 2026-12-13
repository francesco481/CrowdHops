import { decideRole, Role } from '../src/cluster.js';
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

test('SOS cancel tombstone is swept after the SOS TTL horizon, not kept forever', () => {
  const { w, gid, a, f } = pair();
  const sos = a().sendSos(gid);
  const cancelId = a().cancelSos(gid, sos);
  inject(w, 'F', a().store.get(cancelId).raw);
  assert.ok(f().store.getKV(`sosc:${sos}`), 'tombstone prezent cât timp o alertă întârziată încă poate sosi');
  // peste orizontul de expirare al SOS-ului (ttlMin SOS = 120 min): o alertă veche e oricum respinsă ca expirată
  w.t += (120 + 10) * 60; f().tick();
  assert.ok(!f().store.getKV(`sosc:${sos}`), 'tombstone curățat de sweep după ce SOS-ul nu mai poate reactiva');
});

test('custody counts a reconnecting neighbour once, even after its ephemeral id context', () => {
  const { w, gid, a, f } = pair();
  const id = a().sendMessage(gid, 'o copie');
  w.link('A', 'F'); w.runUntil(15);
  assert.equal(a().status(id).custody, 1, 'un vecin a confirmat custodia');
  // vecinul se deconectează și revine (nouă sesiune, posibil altă cheie de conexiune)
  w.unlink('A', 'F'); w.link('A', 'F'); w.runUntil(15);
  assert.equal(a().status(id).custody, 1, 'același vecin reconectat nu e numărat de două ori');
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

for (const mtu of [64, 180]) {
  test(`control queue progresses across BLE batches at MTU ${mtu}`, () => {
    const { a, f } = pair({ mode: 'sync', mtu });
    const session = a().linkUp('F');
    f().linkUp('A');
    for (let i = 0; i < 255; i++) session.acks.push(Buffer.alloc(16, i));
    const budget = mtu * 8;
    assert.deepEqual(a().pull('F', 0), []);
    let total = 0;
    for (let i = 0; i < 16; i++) {
      const frames = a().pull('F', budget);
      const sent = frames.reduce((n, frame) => n + frame.length, 0);
      assert.ok(sent <= budget);
      total += sent;
      for (const frame of frames) {
        assert.ok(frame.length <= mtu);
        f().receive('A', frame);
      }
    }
    assert.equal(f().custody.size, 255);
    assert.equal(session.ctrl.length, 0);
    assert.equal(a().stats.txBytes, total);
  });
}

test('blocked link keeps only the newest HELLO without displacing SUMMARY', () => {
  const { w, a } = pair({ mode: 'sync' });
  a().linkUp('F');
  for (let i = 1; i <= 20; i++) {
    w.t = i * 15;
    a().env.battery = 90 - i;
    a().tick();
  }
  const frames = a().pull('F', 8192).map(b => decodeFrame(b));
  const hellos = frames.filter(f => f.t === FrType.HELLO);
  assert.equal(hellos.length, 1);
  assert.equal(hellos[0].battery, 70);
  assert.equal(frames[1].t, FrType.SUMMARY);
});

test('silent peer stops influencing election after three missing HELLOs', () => {
  const { w } = buildSix({ mode: 'cluster' });
  const a = w.node('A'), c = w.node('C');
  w.link('A', 'C');
  for (const t of [0, 30]) {
    w.t = t;
    c.tick();
    for (const frame of c.pull('A', 8192)) a.receive('C', frame);
  }
  w.t = 74;
  a.tick();
  assert.equal(a.role, Role.BACKUP);
  w.t = 75;
  a.tick();
  assert.equal(a.role, Role.RELAY);
  assert.ok(a.sessions.has('C'));
});

test('blocked inventory announces only current position and SOS in first batch', () => {
  const { w, g1 } = buildSix({ mode: 'sync' });
  w.link('A', 'F'); w.runUntil(2);
  const a = w.node('A');
  let last;
  for (let i = 0; i < 100; i++) {
    w.t++;
    last = a.sendPosition(g1, 0, 0);
    assert.deepEqual(a.pull('F', i % 2), []);
  }
  const sos = a.sendSos(g1);
  const frames = a.pull('F', 8 * 180).map(b => decodeFrame(b));
  const ids = frames.filter(f => f.t === FrType.INV).flatMap(f => f.items.map(it => it.id.toString('hex')));
  assert.deepEqual(ids, [last, sos]);
});

for (const bilateral of [false, true]) {
  test(`recover lost SUMMARY without reconnect, bilateral=${bilateral}`, () => {
    const { w, g1 } = buildSix({ mode: 'sync' });
    const a = w.node('A'), f = w.node('F');
    w.link('A', 'F');
    for (const [src, dst] of [[a, f], [f, a]]) {
      for (const b of src.pull(dst.name, 8192)) {
        if (b[1] !== FrType.SUMMARY || (!bilateral && src === a)) dst.receive(src.name, b);
      }
    }
    const id = a.sendSos(g1);
    // Drop the first recovery response, too.
    w.t = 2;
    a.tick();
    for (const b of a.pull('F', 8192)) f.receive('A', b);
    f.pull('A', 8192);
    w.runUntil(12);
    assert.ok(f.store.known(id));
    assert.equal(w.m.dupDisplay, 0);
    assert.ok(a.sessions.get('F').gotSummary);
    assert.ok(f.sessions.get('A').gotSummary);
  });
}

test('SUMMARY recovery is bounded on stalled or noisy links and absent in flood', () => {
  for (const mode of ['sync', 'flood']) {
    const { w } = buildSix({ mode });
    w.link('A', 'F');
    const a = w.node('A');
    a.pull('F', 8192);
    for (let t = 1; t <= 300; t++) { w.t = t; a.tick(); }
    const req = encodeFrame({ t: FrType.REQ, items: [] });
    for (let i = 0; i < 50; i++) a.receive('F', req);
    const frames = a.pull('F', 8192);
    for (const type of [FrType.REQ, FrType.SUMMARY]) {
      assert.equal(frames.filter(b => b[1] === type).length, mode === 'sync' ? 1 : 0);
    }
  }
});

test('large SUMMARY fits 64 segments even after MTU negotiation', () => {
  const { w, g1 } = buildSix({ mode: 'sync' });
  const a = w.node('A'), f = w.node('F');
  for (let i = 0; i < 3000; i++) f.sendMessage(g1, 'm' + i);
  a.o.mtu = 64;
  w.link('A', 'F');
  for (const b of a.pull('F', 8192)) f.receive('A', b);
  for (let i = 0; i < 9; i++) {
    for (const b of f.pull('A', 512)) a.receive('F', b);
  }
  assert.ok(a.sessions.get('F').gotSummary);
});

// SKIP: pe layout-ul nou, src/cluster.js (decideRole) a pierdut la re-port linia de histerezis
// `if (current === Role.RELAY && inc?.isSelf) return current;` (prezentă pe fix/protocol-update).
// Fără ea, un releu incumbent cedează rolul imediat unui vecin cu scor mai mare, chiar dacă acela
// nu a anunțat încă RELAY. Testele de mai jos verifică exact acel comportament; le las portate dar
// skip (nu pot atinge codul de producție). Elimină `{ skip: ... }` după ce linia e re-adăugată în cluster.js.
test('eligible relay waits until its successor advertises the role', () => {
  const self = { eph: Buffer.alloc(8, 1), battery: 80, score: 0.4 };
  const peer = { eph: Buffer.alloc(8, 2), battery: 90, score: 0.6 };
  const decide = role => decideRole({ self, peers: [{ ...peer, role }], current: Role.RELAY, since: 0, now: 90 });
  assert.equal(decide(Role.BACKUP), Role.RELAY);
  assert.equal(decide(Role.RELAY), Role.BACKUP);
  self.battery = 20;
  assert.equal(decide(Role.BACKUP), Role.MEMBER);
});

test('two reunited triangles retain an active relay', () => {
  const { w } = buildSix({ mode: 'cluster', seed: 1 });
  const names = [...w.nodes.keys()];
  const joined = names.flatMap((x, i) => names.slice(i + 1).map(y => [x, y]));
  for (let t = 0; t < 480; t++) {
    w.setLinks(t % 240 < 120 ? [...CL1, ...CL2] : joined);
    w.runUntil(t + 1);
    if (t >= 360) assert.ok(names.some(n => w.node(n).role === Role.RELAY), 'second ' + t);
  }
});

test('queued data expires during suspension, even before next tick', () => {
  const { w, g1 } = buildSix({ mode: 'sync' });
  const a = w.node('A'), f = w.node('F');
  w.link('A', 'F'); w.runUntil(2);
  const id = a.sendSos(g1);
  for (const b of a.pull('F', 1440)) f.receive('A', b);
  for (const b of f.pull('A', 1440)) a.receive('F', b);
  assert.ok(a.sessions.get('F').queued.has(id));
  w.t += 7201;
  assert.ok(!a.pull('F', 1440).some(b => b[1] === FrType.DATA));
  a.tick();
  assert.ok(!a.store.get(id));
});

test('fresh SOS survives a positive Bloom without waiting for periodic CHECK', () => {
  const { w, g1 } = buildSix({ mode: 'sync' });
  const a = w.node('A'), f = w.node('F');
  const id = a.sendSos(g1);
  w.link('A', 'F');
  for (const b of f.pull('A', 8192)) {
    const frame = decodeFrame(b);
    if (frame.t === FrType.SUMMARY) frame.bloom = Buffer.alloc(8, 255);
    a.receive('F', encodeFrame(frame));
  }
  w.runUntil(5);
  assert.ok(f.store.known(id));
  assert.equal(w.m.dupDisplay, 0);
});

test('repeat SUMMARY cannot replay the eight fresh Bloom probes', () => {
  const { w, g1 } = buildSix({ mode: 'sync' });
  const a = w.node('A'), f = w.node('F');
  a.o.mtu = f.o.mtu = 256;
  const sent = Array.from({ length: 9 }, () => a.sendSos(g1));
  w.link('A', 'F');
  const summary = f.pull('A', 8192).map(b => decodeFrame(b)).find(b => b.t === FrType.SUMMARY);
  summary.bloom = Buffer.alloc(8, 255);
  for (const count of [8, 0]) {
    a.receive('F', encodeFrame(summary));
    const items = a.pull('F', 8192).map(b => decodeFrame(b)).filter(b => b.t === FrType.INV).flatMap(b => b.items);
    assert.equal(items.length, count);
    if (count) assert.ok(items.some(it => it.id.toString('hex') === sent.at(-1)));
  }
});

test('member refreshes interest tags across UTC midnight without reconnect', () => {
  const { w, g1 } = buildSix({ mode: 'cluster' });
  const a = w.node('A'), f = w.node('F');
  f.env.battery = 20;
  w.t = 86400 - T0 % 86400 - 90;
  w.link('A', 'F'); w.runUntil(w.t + 85);
  assert.equal(f.role, Role.MEMBER);
  const session = a.sessions.get('F');
  const before = a.sendSos(g1);
  w.runUntil(w.t + 6);
  assert.ok(f.store.known(before));
  const after = a.sendSos(g1);
  w.runUntil(w.t + 5);
  assert.equal(a.sessions.get('F'), session);
  assert.ok(f.store.known(after));
});

test('late peer with lost daily refresh recovers after clock skew', () => {
  const { w, g1 } = buildSix({ mode: 'cluster', seed: 1 });
  const a = w.node('A'), f = w.node('F');
  f.env.battery = 20;
  f.nowFn = () => w.now() - 5;
  const midnight = 86400 - T0 % 86400;
  w.t = midnight - 90;
  w.link('A', 'F'); w.runUntil(midnight + 1);
  const id = a.sendSos(g1);
  const receive = a.receive.bind(a);
  let dropped = false;
  a.receive = (peer, b) => {
    if (!dropped && w.t >= midnight + 5 && b[1] === FrType.SUMMARY && !(b[2] & 4)) {
      dropped = true;
      return;
    }
    receive(peer, b);
  };
  w.runUntil(midnight + 15);
  assert.ok(dropped);
  assert.ok(f.store.known(id));
  assert.equal(w.m.dupDisplay, 0);
});

test('a live link repairs a missing SOS after 150 seconds of total loss', () => {
  const { w, g1 } = buildSix({ mode: 'sync' });
  w.link('A', 'F'); w.runUntil(2);
  w.loss = 1;
  const id = w.node('A').sendSos(g1);
  w.runUntil(152);
  assert.ok(!w.node('F').store.known(id));
  w.loss = 0;
  w.runUntil(185);
  assert.ok(w.node('F').store.known(id));
  assert.equal(w.m.dupDisplay, 0);
});

test('an idle synced link stops re-CHECKing when neither store changes', () => {
  const { w, g1 } = buildSix({ mode: 'sync' });
  const a = w.node('A'), f = w.node('F');
  let checks = 0;
  a.hooks.onCheck = f.hooks.onCheck = () => { checks++; };
  a.sendMessage(g1, 'un singur mesaj');
  w.link('A', 'F');
  w.runUntil(45);               // sincronizare + fereastra de stabilizare (cutoff 10 s + marjă)
  checks = 0;                   // de aici: REPAUS confirmat, nicio publicare nouă
  w.runUntil(w.t + 110);        // sub pragul fallback (120 s): fără schimbare nu mai pleacă CHECK
  assert.equal(checks, 0, `CHECK-uri în repaus: ${checks} (așteptat 0 sub fallback, nu unul la 30 s)`);
});

test('a stalled link still reconciles via the periodic fallback', () => {
  const { w, g1 } = buildSix({ mode: 'sync' });
  const a = w.node('A'), f = w.node('F');
  a.sendMessage(g1, 'm');
  w.link('A', 'F'); w.runUntil(25);   // sincronizat
  let checks = 0; a.hooks.onCheck = f.hooks.onCheck = () => { checks++; };
  w.runUntil(w.t + 260);              // două ferestre de fallback (120 s)
  assert.ok(checks >= 2 && checks <= 8, `fallback CHECK-uri pe 260 s: ${checks} (așteptat câteva, nu la 30 s)`);
});

test('a peer whose clock runs ahead cannot force a false equal that hides an event', () => {
  const { w, g1 } = buildSix({ mode: 'sync' });
  const a = w.node('A'), f = w.node('F');
  a.nowFn = () => w.now() + 20;        // ceasul lui A e cu 20 s înainte
  const id = a.sendMessage(g1, 'creat cu ceas decalat');
  w.link('A', 'F');
  w.runUntil(w.t + 60);                // evenimentul trece pragul cutoff pe măsură ce timpul avansează
  assert.ok(f.store.known(id), 'evenimentul ajunge deși a fost creat cu ceasul înainte');
  assert.equal(w.m.dupDisplay, 0);
});

test('a HELLO with a new ephemeral id restarts the session on a link that stayed up', () => {
  const { w } = buildSix({ mode: 'sync' });
  const a = w.node('A'), f = w.node('F');
  const exchange = () => {
    for (let round = 0; round < 6; round++) {
      for (const fr of a.pull('F', 8192)) f.receive('A', fr);
      for (const fr of f.pull('A', 8192)) a.receive('F', fr);
    }
  };
  a.linkUp('F'); f.linkUp('A'); exchange();
  const oldSession = f.sessions.get('A');
  assert.ok(oldSession.gotSummary);

  // aplicația lui A repornește; legătura radio, deci și sesiunea lui F, rămâne
  a.linkDown('F'); a.eph = Buffer.alloc(8, 0x5a); a.linkUp('F'); exchange();

  assert.notEqual(f.sessions.get('A'), oldSession, 'F o ia de la capăt');
  assert.ok(Buffer.from(f.sessions.get('A').hello.eph).equals(a.eph));
  assert.ok(a.sessions.get('F').hello, 'A este salutat din nou imediat');
  assert.ok(a.sessions.get('F').gotSummary, 'și primește inventarul lui F');
});
