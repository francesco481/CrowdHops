// Probă LAN între două procese/dispozitive, fără Ditto, cont cloud sau internet. TCP: fiecare cadru = len u16 BE | cadru.
// Grup SINTETIC de test (chei fixe publice — doar pentru probă): gid=07×16, epoca 1 = 42×32,
// identități din semințe a1×32 (A, admin) și f1×32 (F) prin newIdentity(seed).
//   node scenarios/lan-probe.js --role F --listen 47800
//   node scenarios/lan-probe.js --role A --connect 127.0.0.1:47800 --count 10
// Ieșire 0 ⇔ A: count confirmări autentificate primite; F: count mesaje afișate exact o dată.
import net from 'node:net';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import * as C from '../src/crypto.js';
import { MeshNode } from '../src/node.js';
import { FileBackend } from '../src/store.js';

const arg = (k, d) => { const i = process.argv.indexOf(`--${k}`); return i > 0 ? process.argv[i + 1] : d; };
const role = arg('role', 'A'), count = +arg('count', 10), timeoutS = +arg('timeout', 60);
const ids = { A: C.newIdentity(Buffer.alloc(32, 0xa1)), F: C.newIdentity(Buffer.alloc(32, 0xf1)) };
function probeGroup() {
  const g = { gid: Buffer.alloc(16, 0x07), admin: ids.A.signPub, cur: 1, epochs: new Map([[1, { key: Buffer.alloc(32, 0x42), start: 0 }]]), members: new Map() };
  C.addMember(g, ids.A); C.addMember(g, ids.F); return g;
}
const dir = arg('dir', fs.mkdtempSync(path.join(os.tmpdir(), `probe-${role}-`)));
const t0 = Date.now();
const display = new Map(); const receipts = new Set(); const sentAt = new Map();
const node = new MeshNode({
  name: role, me: ids[role], groups: [probeGroup()], backend: new FileBackend(path.join(dir, 'log.bin')), now: () => Date.now() / 1000,
  opts: { mode: 'sync', rcptBatchS: 1 },
  hooks: {
    onDisplay: (_, ev) => { display.set(ev.id, (display.get(ev.id) ?? 0) + 1); if (ev.type === 'msg') console.log(`afișat ${ev.text} (+${Date.now() - t0} ms)`); },
    onReceipt: (_, r) => { receipts.add(r.msg); const s = sentAt.get(r.msg); console.log(`confirmare ${r.msg.slice(0, 8)} după ${s ? Date.now() - s : '?'} ms`); },
  },
});
const gid = Buffer.alloc(16, 0x07).toString('hex');

function attach(sock, peer) {
  node.linkUp(peer); let buf = Buffer.alloc(0);
  sock.on('data', (d) => {
    buf = Buffer.concat([buf, d]);
    while (buf.length >= 2) { const n = buf.readUInt16BE(0); if (buf.length < 2 + n) break; node.receive(peer, buf.subarray(2, 2 + n)); buf = buf.subarray(2 + n); }
  });
  const pump = setInterval(() => { for (const f of node.pull(peer, 64 * 1024)) { const h = Buffer.alloc(2); h.writeUInt16BE(f.length); sock.write(Buffer.concat([h, f])); } }, 20);
  sock.on('close', () => { clearInterval(pump); node.linkDown(peer); });
  sock.on('error', () => {});
}
setInterval(() => node.tick(), 1000);
if (arg('listen')) net.createServer((s) => attach(s, `${s.remoteAddress}:${s.remotePort}`)).listen(+arg('listen'), () => console.log(`${role} ascultă pe ${arg('listen')}`));
if (arg('connect')) {
  const [h, p] = arg('connect').split(':'); const s = net.connect(+p, h, () => console.log(`${role} conectat`)); attach(s, arg('connect'));
}
if (role === 'A') for (let i = 1; i <= count; i++) setTimeout(() => { const id = node.sendMessage(gid, `PROBA-${i}`); sentAt.set(id, Date.now()); }, 500 + i * 100);
const done = () => role === 'A' ? receipts.size >= count : [...display.values()].length >= count;
const iv = setInterval(() => {
  if (done() || Date.now() - t0 > timeoutS * 1000) {
    const dups = [...display.values()].filter((v) => v > 1).length;
    const ok = done() && dups === 0;
    console.log(`${role}: afișate=${display.size} dubluri=${dups} confirmări=${receipts.size} ⇒ ${ok ? 'OK' : 'EȘEC'}`);
    clearInterval(iv); setTimeout(() => process.exit(ok ? 0 : 1), 1500);
  }
}, 200);
