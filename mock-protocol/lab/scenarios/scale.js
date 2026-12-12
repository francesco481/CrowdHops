// Simulare la scară (SIMULARE, criptografie reală, mobilitate sintetică). Aceeași sămânță ⇒ aceleași trasee și pierderi
// pentru toate modurile, deci comparația flood/sync/cluster se face pe aceleași contacte.
//   node scenarios/scale.js --n 100 --mode cluster --seed 1 [--pos 30] [--dur 1200] [--drain 300] [--json]
//   node scenarios/scale.js --batch "100,500,1000" --modes "flood,sync,cluster" --seeds "1,2,3" [--pos 30]
import fs from 'node:fs';
import { World, T0, mulberry32, pct } from '../src/sim/sim.js';
import { Mobility } from '../src/sim/mobility.js';
import * as C from '../src/crypto.js';
import { EvType } from '../src/codec.js';

const arg = (k, d) => { const i = process.argv.indexOf(`--${k}`); return i > 0 ? process.argv[i + 1] : d; };

export function runScale({ n, mode, seed, posEvery = 30, dur = 1200, drain = 300, msgEvery = 300, loss = 0.02, groupSize = 6 }) {
  const t0 = performance.now();
  const w = new World({ seed, loss, dt: 0.5, opts: { mode, storeBytes: 2 << 20 } });
  // Identitățile și mobilitatea au propriile generatoare, cu semințe derivate, ca să fie identice între moduri.
  const mrand = mulberry32(seed * 7919 + 1), wrand = mulberry32(seed * 104729 + 3);
  const mob = new Mobility({ n, groupSize, rand: mrand });
  const idr = mulberry32(seed * 31 + 5); const rb = (k) => Buffer.from(Array.from({ length: k }, () => Math.floor(idr() * 256)));
  const ids = Array.from({ length: n }, () => C.newIdentity(rb(32)));
  const nG = Math.ceil(n / groupSize); const gids = [];
  for (let g = 0; g < nG; g++) {
    const members = ids.slice(g * groupSize, Math.min(n, (g + 1) * groupSize));
    const grp = C.newGroup(members[0], T0, rb); members.slice(1).forEach((m) => C.addMember(grp, m));
    const inv = C.makeInvite(grp, members[0]); gids.push({ gid: grp.gid.toString('hex'), inv, size: members.length });
  }
  for (let i = 0; i < n; i++) {
    const g = Math.floor(i / groupSize);
    w.addNode(String(i), { me: ids[i], groups: [C.acceptInvite(gids[g].inv)], cluster: g, env: { battery: Math.floor(20 + wrand() * 80) } });
  }
  // sarcină: mesaje Poisson (medie msgEvery s/nod) și poziții la posEvery s (fază aleatoare), oprite la dur
  const nextMsg = Array.from({ length: n }, () => -Math.log(1 - wrand()) * msgEvery);
  const nextPos = Array.from({ length: n }, () => wrand() * posEvery);
  const msgs = new Map(); // id -> {t, g, from}
  let curLinks = [];
  while (w.t < dur + drain) {
    if (Math.abs(w.t - Math.round(w.t)) < 1e-9) {
      mob.step(w.t, 1);
      curLinks = mob.links(curLinks);
      w.setLinks(curLinks.map(([a, b]) => [String(a), String(b)]));
      if (w.t < dur) for (let i = 0; i < n; i++) {
        const g = Math.floor(i / groupSize), node = w.node(String(i));
        if (w.t >= nextMsg[i]) { nextMsg[i] += -Math.log(1 - wrand()) * msgEvery; const id = node.sendMessage(gids[g].gid, `sintetic ${i}/${Math.round(w.t)}`); msgs.set(id, { t: w.t, g, from: i }); }
        if (posEvery > 0 && w.t >= nextPos[i]) { nextPos[i] += posEvery; node.sendPosition(gids[g].gid, 0.001 * (i % 97), 0.001 * g, 10); }
      }
    }
    w.step();
  }
  // metrici
  const lat = []; let delivered = 0, expected = 0;
  const firstDisp = new Map(); const hop = []; for (const d of w.m.display) if (d.type === 'msg') { firstDisp.set(`${d.node}|${d.id}`, d.t); if (d.lastHop != null) hop.push(d.lastHop); }
  for (const [id, m] of msgs) {
    const size = gids[m.g].size;
    for (let k = 0; k < size; k++) {
      const r = m.g * groupSize + k; if (r === m.from) continue;
      expected++; const t = firstDisp.get(`${r}|${id}`);
      if (t != null) { delivered++; lat.push(t - m.t); }
    }
  }
  // vechimea poziției afișate pentru fiecare pereche de prieteni, la final (0 = nicio poziție)
  const ages = []; let noPos = 0; const nowS = Math.floor(w.now());
  for (let i = 0; i < n; i++) {
    const g = Math.floor(i / groupSize); const node = w.node(String(i));
    for (let k = 0; k < gids[g].size; k++) {
      const j = g * groupSize + k; if (j === i) continue;
      const p = node.position(gids[g].gid, ids[j].memberId.toString('hex'));
      if (!p) noPos++; else ages.push(nowS - p.created - drain);
    }
  }
  let peakStore = 0, roleChanges = 0; for (const r of w.nodes.values()) { peakStore = Math.max(peakStore, r.node.store.bytes); roleChanges += r.node.stats.roleChanges; }
  const total = w.m.bytes.local + w.m.bytes.inter;
  return {
    n, mode, seed, posEvery, dur, drain, loss,
    msgs: msgs.size, expected, delivered, rate: +(delivered / expected).toFixed(4),
    p50: pct(lat, 50), p95: pct(lat, 95), hopP50: pct(hop, 50), hopP95: pct(hop, 95),
    dupDisplay: w.m.dupDisplay, posReversal: w.m.posReversal,
    bytesTotal: total, bytesCtrl: w.m.bytes.ctrl, bytesData: w.m.bytes.data,
    bytesPerDelivered: Math.round(total / Math.max(1, delivered)),
    posAgeP50: pct(ages, 50), posAgeP95: pct(ages, 95), posMissing: noPos,
    peakStoreKB: Math.round(peakStore / 1024), roleChangesPerNodeHour: +((roleChanges / n) * (3600 / (dur + drain))).toFixed(2),
    frames: w.m.frames, lostFrames: w.m.lost, runtimeS: +((performance.now() - t0) / 1000).toFixed(1),
  };
}

const isMain = import.meta.url === `file://${process.argv[1]}`;
if (isMain) {
  const out = [];
  const pos = +arg('pos', 30), dur = +arg('dur', 1200), drain = +arg('drain', 300);
  if (arg('batch')) {
    for (const n of arg('batch').split(',').map(Number)) for (const seed of arg('seeds', '1').split(',').map(Number)) for (const mode of arg('modes', 'flood,sync,cluster').split(',')) {
      const r = runScale({ n, mode, seed, posEvery: pos, dur, drain }); out.push(r);
      console.error(JSON.stringify(r));
    }
  } else out.push(runScale({ n: +arg('n', 100), mode: arg('mode', 'cluster'), seed: +arg('seed', 1), posEvery: pos, dur, drain }));
  if (arg('out')) { fs.mkdirSync('results', { recursive: true }); fs.writeFileSync(arg('out'), JSON.stringify(out, null, 2)); }
  if (process.argv.includes('--json')) console.log(JSON.stringify(out, null, 2)); else console.table(out.map(({ n, mode, seed, posEvery, rate, p50, p95, hopP95, dupDisplay, posReversal, bytesPerDelivered, bytesCtrl, bytesData, posAgeP95, peakStoreKB, runtimeS }) => ({ n, mode, seed, posEvery, rate, p50, p95, hopP95, dupDisplay, posReversal, bytesPerDelivered, bytesCtrl, bytesData, posAgeP95, peakStoreKB, runtimeS })));
}
