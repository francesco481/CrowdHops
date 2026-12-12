// Scenariul de punte A–B–C ↔ D–E–F (SIMULARE, criptografie reală). Cod de ieșire 0 = toate verificările trec.
// Rulează: node scenarios/bridge.js [--json]
import fs from 'node:fs';
import { buildSix, CL1, CL2, TEXT_M, plaintextOnDisk, NAMES } from '../src/sim/six.js';
import { CryptoError } from '../src/crypto.js';
import * as C from '../src/crypto.js';

const checks = []; const rows = [];
const check = (scn, name, ok, detail = '') => { checks.push({ scn, name, ok: !!ok, detail }); };

// Faza comună: A scrie offline M, P1, P2, repornește, apoi intră în clusterul 1.
function phaseA(s) {
  const { w, g1 } = s;
  w.setLinks([['B', 'C'], ...CL2]);
  w.runUntil(2); s.M = w.node('A').sendMessage(g1, TEXT_M);
  s.P1 = w.node('A').sendPosition(g1, 1.0001, 2.0001);
  w.runUntil(4); s.P2 = w.node('A').sendPosition(g1, 1.0002, 2.0002);
  w.runUntil(6); w.restart('A');
  check(s.name, 'A: M persistă după restart offline', w.node('A').messages().some((m) => m.id === s.M));
  check(s.name, 'A: P1 înlocuit local de P2 înainte de transmitere', !w.node('A').store.has(s.P1) && w.node('A').store.has(s.P2));
  w.runUntil(8); w.setLinks([...CL1, ...CL2]);
  w.runUntil(30);
}
function verifyF(s, label) {
  const { w, g1 } = s; const F = w.node('F');
  const n = F.messages().filter((m) => m.id === s.M).length;
  check(s.name, `${label}: F afișează M exact o dată`, n === 1, `n=${n}`);
  const pos = F.position(g1, s.hexId('A'));
  const p2seq = w.m.published.get(s.P2)?.seq;
  check(s.name, `${label}: F afișează P2 (cea mai nouă)`, pos && pos.seq === p2seq, JSON.stringify(pos && { seq: pos.seq, lat: pos.lat }));
  const p1Anywhere = NAMES.filter((x) => x !== 'A').some((x) => w.node(x).store.has(s.P1) || w.node(x).store.seen.has(s.P1));
  check(s.name, `${label}: P1 nu a părăsit telefonul lui A`, !p1Anywhere);
}
function verifyRelaysBlind(s) {
  const { w } = s;
  for (const r of ['B', 'C', 'D', 'E']) {
    const n = w.node(r); const e = n.store.get(s.M);
    if (!e) continue;
    let code = 'OPENED';
    try { C.openEvent(e.env, n.myGroups(), w.now()); } catch (err) { code = err.code; }
    check(s.name, `releul ${r} are copia lui M dar nu o poate deschide`, code === 'NO_KEY', code);
    check(s.name, `releul ${r}: textul lui M nu apare pe disc`, !plaintextOnDisk(w, r, 'M-sintetic'));
  }
}
const deliveredAt = (w, node, id) => w.m.display.find((d) => d.node === node && d.id === id)?.t;

function bridgeForward(mode) {
  const s = buildSix({ mode }); s.name = `punte/${mode}`; const { w } = s;
  phaseA(s);
  const before = { ...w.m.bytes };
  w.setLinks([['A', 'B'], ...CL2]);              // C pleacă
  w.runUntil(40); w.setLinks([['A', 'B'], ...CL2, ['C', 'D']]); const tContact = w.t;
  w.runUntil(45); s.R = w.node('F').sendMessage(s.g1, 'R-sintetic de la F');
  w.runUntil(80);
  verifyF(s, 'înainte'); verifyRelaysBlind(s);
  const tF = deliveredAt(w, 'F', s.M);
  // C se întoarce în clusterul 1 ⇒ răspunsul lui F și confirmarea ajung la A
  w.setLinks([...CL1, ...CL2]); w.runUntil(120);
  const back = w.node('A').messages().filter((m) => m.id === s.R).length;
  check(s.name, 'invers: A afișează R exact o dată', back === 1, `n=${back}`);
  const rc = w.node('A').status(s.M).receipts;
  check(s.name, 'A primește confirmarea autentificată a lui F pentru M', rc.includes(s.hexId('F')), JSON.stringify(rc));
  check(s.name, 'zero dubluri afișate', w.m.dupDisplay === 0, w.m.dupDisplay);
  check(s.name, 'zero reveniri la poziții vechi', w.m.posReversal === 0);
  rows.push({ scn: s.name, mode, syncAfterContactS: tF != null ? +(tF - tContact).toFixed(2) : null, bytesLocal: w.m.bytes.local, bytesInter: w.m.bytes.inter, bytesCtrl: w.m.bytes.ctrl, bytesData: w.m.bytes.data, interAtContact: w.m.bytes.inter - before.inter, roleChanges: NAMES.reduce((a, n) => a + w.node(n).stats.roleChanges, 0) });
  s.txByType = w.txByType();
  return s;
}

// C cade la jumătatea transferului; B (rezervă, fără cheia lui G1) preia; apoi C revine cu date vechi.
function midTransferFailure() {
  const s = buildSix({ mode: 'cluster' }); s.name = 'cădere/cluster'; const { w } = s;
  phaseA(s);
  w.setLinks([['A', 'B'], ...CL2]); w.runUntil(40);
  let fragsC = 0, fragsB = 0, killed = false;
  const frags = (n) => { n.hooks.onFragSent = (nd, sess, id) => { if (id === s.M && sess.peer === 'D') { if (nd.name === 'C') fragsC++; if (nd.name === 'B') fragsB++; } }; };
  frags(w.node('C')); frags(w.node('B'));
  w.bpsOverride.set(w.key('C', 'D'), 600); // legătură BLE congestionată: ~1 fragment per pas
  w.setLinks([['A', 'B'], ...CL2, ['C', 'D']]);
  while (!killed && w.t < 60) { w.step(); if (fragsC >= 1 && !w.node('D').store.has(s.M)) { w.kill('C'); killed = true; } }
  const partial = w.node('D').reasm.get(s.M);
  check(s.name, 'C oprit la jumătatea transferului (D are M parțial)', killed && partial && partial.mask !== (1 << partial.cnt) - 1, partial && `mask=${partial.mask.toString(2)}/${partial.cnt}`);
  // B pleacă din clusterul 1 și întâlnește D
  w.runUntil(50); w.setLinks([...CL2, ['B', 'D']]); frags(w.node('B'));
  w.runUntil(80);
  const cnt = partial?.cnt ?? 0;
  check(s.name, 'B trimite doar fragmentele lipsă', fragsB > 0 && fragsB < cnt, `B a trimis ${fragsB}/${cnt}`);
  verifyF(s, 'după preluarea de B');
  verifyRelaysBlind(s);
  // C revine (restart cu datele vechi) și se reconectează la D
  w.revive('C'); w.setLinks([...CL2, ['B', 'D'], ['C', 'D']]); w.runUntil(110);
  check(s.name, 'după revenirea lui C: zero dubluri', w.m.dupDisplay === 0, w.m.dupDisplay);
  check(s.name, 'F tot o singură dată', w.node('F').messages().filter((m) => m.id === s.M).length === 1);
  rows.push({ scn: s.name, mode: 'cluster', fragsResumed: `${fragsB}/${cnt}`, bytesLocal: w.m.bytes.local, bytesInter: w.m.bytes.inter });
}

// Releul C dispare definitiv; B duce copia.
function relayGone() {
  const s = buildSix({ mode: 'cluster' }); s.name = 'fără-releu/cluster'; const { w } = s;
  phaseA(s);
  w.kill('C'); w.setLinks([['A', 'B'], ...CL2]); w.runUntil(40);
  w.setLinks([...CL2, ['B', 'D']]); w.runUntil(80);
  verifyF(s, 'prin B'); verifyRelaysBlind(s);
  rows.push({ scn: s.name, mode: 'cluster', deliveredF: !!deliveredAt(w, 'F', s.M) });
}

// Contraprobă: fără punte, M nu ajunge la F și rămâne stocat.
function noBridge() {
  const s = buildSix({ mode: 'cluster' }); s.name = 'contraprobă/fără-punte'; const { w } = s;
  phaseA(s); w.runUntil(80);
  check(s.name, 'F NU primește M fără rută', !w.node('F').messages().some((m) => m.id === s.M));
  check(s.name, 'M rămâne stocat la A pentru un contact viitor', w.node('A').store.has(s.M));
  rows.push({ scn: s.name, mode: 'cluster', deliveredF: false, bytesInter: w.m.bytes.inter });
}

// Simultan: ambele clustere au date noi la momentul punții.
function simultaneous() {
  const s = buildSix({ mode: 'cluster' }); s.name = 'simultan/cluster'; const { w } = s;
  phaseA(s);
  const Fm = w.node('F').sendMessage(s.g1, 'F-sintetic simultan'); w.node('F').sendPosition(s.g1, 3.0001, 4.0001);
  w.runUntil(35); w.setLinks([['A', 'B'], ...CL2]); w.runUntil(40);
  w.setLinks([['A', 'B'], ...CL2, ['C', 'D']]); w.runUntil(70);
  verifyF(s, 'simultan');
  check(s.name, 'C a preluat mesajul lui F pentru drumul înapoi', w.node('C').store.has(Fm));
  w.setLinks([...CL1, ...CL2]); w.runUntil(100);
  check(s.name, 'A afișează mesajul lui F o dată', w.node('A').messages().filter((m) => m.id === Fm).length === 1);
  check(s.name, 'A vede poziția lui F', !!w.node('A').position(s.g1, s.hexId('F')));
  rows.push({ scn: s.name, mode: 'cluster', bytesInter: w.m.bytes.inter });
}

for (const mode of ['cluster', 'sync', 'flood']) bridgeForward(mode);
midTransferFailure(); relayGone(); noBridge(); simultaneous();

const failed = checks.filter((c) => !c.ok);
if (process.argv.includes('--json')) console.log(JSON.stringify({ rows, checks }, null, 2));
else {
  for (const c of checks) console.log(`${c.ok ? 'OK  ' : 'FAIL'} [${c.scn}] ${c.name}${c.detail !== '' && !c.ok ? ` (${c.detail})` : ''}`);
  console.table(rows);
  console.log(`${checks.length - failed.length}/${checks.length} verificări trecute (SIMULARE)`);
}
fs.mkdirSync(new URL('../results/', import.meta.url), { recursive: true });
fs.writeFileSync(new URL('../results/bridge.json', import.meta.url), JSON.stringify({ rows, checks }, null, 2));
process.exit(failed.length ? 1 : 0);
