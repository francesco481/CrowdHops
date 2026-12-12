// Șase noduri sintetice. Cluster radio 1 = {A,B,C}, cluster radio 2 = {D,E,F}.
// Grup autorizat G1 = {A (admin), F}: singurii care pot citi. G2 = {B (admin), C, D, E}: relee fără cheia lui G1.
import { World, T0 } from './sim.js';
import * as C from '../crypto.js';

export const NAMES = ['A', 'B', 'C', 'D', 'E', 'F'];
export const BATTERY = { A: 60, B: 80, C: 95, D: 95, E: 70, F: 50 };
export const CLUSTER = { A: 1, B: 1, C: 1, D: 2, E: 2, F: 2 };
// text sintetic lung (~200 caractere) ⇒ plic de 3 fragmente, ca reluarea parțială să fie observabilă
export const TEXT_M = 'M-sintetic: ' + 'abcdefghij'.repeat(19);

export function buildSix({ mode = 'cluster', seed = 11, loss = 0, cx = C } = {}) {
  const w = new World({ seed, loss, opts: { mode }, cx });
  const ids = Object.fromEntries(NAMES.map((n, i) => [n, C.newIdentity(Buffer.alloc(32, i + 1))]));
  const rnd = (n) => Buffer.from(Array.from({ length: n }, () => Math.floor(w.rand() * 256)));
  const g1 = C.newGroup(ids.A, T0, rnd); C.addMember(g1, ids.F);
  const g2 = C.newGroup(ids.B, T0, rnd); ['C', 'D', 'E'].forEach((n) => C.addMember(g2, ids[n]));
  const inv1 = C.makeInvite(g1, ids.A), inv2 = C.makeInvite(g2, ids.B);
  for (const n of NAMES) {
    const groups = n === 'A' || n === 'F' ? [C.acceptInvite(inv1, ids.A.signPub)] : [C.acceptInvite(inv2, ids.B.signPub)];
    w.addNode(n, { me: ids[n], groups, cluster: CLUSTER[n], env: { battery: BATTERY[n] } });
  }
  return { w, ids, g1: g1.gid.toString('hex'), g2: g2.gid.toString('hex'), hexId: (n) => ids[n].memberId.toString('hex') };
}

export const CL1 = [['A', 'B'], ['A', 'C'], ['B', 'C']];
export const CL2 = [['D', 'E'], ['D', 'F'], ['E', 'F']];

// Verifică dacă un text în clar apare în jurnalul unui nod (ce ar vedea cine citește discul releului).
export function plaintextOnDisk(w, name, text) {
  const raw = Buffer.concat(w.nodes.get(name).backend.buf);
  return raw.includes(Buffer.from(text));
}
