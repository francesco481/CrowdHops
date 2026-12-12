import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { FileBackend, EventStore } from '../src/store.js';
import { decodeEnvelope, EvType } from '../src/codec.js';
import * as C from '../src/crypto.js';

const T = 1_800_000_000;
const me = C.newIdentity(Buffer.alloc(32, 1));
const g = C.newGroup(me, T, (n) => Buffer.alloc(n, 4));
let n = 0;
const ev = (type = EvType.MSG, extra = {}) => { n++; return decodeEnvelope(C.sealEvent({ g, me, type, body: type === EvType.POS ? C.posBody(1, 1, 1) : C.msgBody('m' + n), created: T, ttlMin: 60, id: Buffer.alloc(16, n), ...extra })); };
const tmp = () => path.join(fs.mkdtempSync(path.join(os.tmpdir(), 'meshlab-')), 'log.bin');

test('restart: evenimente, tombstone-uri și KV supraviețuiesc; dedup după restart', () => {
  const f = tmp(); let s = new EventStore(new FileBackend(f));
  const a = ev(); const b = ev();
  assert.equal(s.put(a, { now: T }), 'stored'); assert.equal(s.put(b, { now: T }), 'stored');
  s.delete(b.id); s.setJSON('k', { v: 1 }); s.be.close();
  s = new EventStore(new FileBackend(f));
  assert.ok(s.has(a.id)); assert.ok(!s.has(b.id));
  assert.equal(s.put(a, { now: T }), 'dup'); assert.equal(s.put(b, { now: T }), 'dup'); // tombstone
  assert.deepEqual(s.getJSON('k'), { v: 1 });
});

test('crash la fiecare octet al ultimei scrieri: datele confirmate anterior rămân intacte', () => {
  const f = tmp(); const s = new EventStore(new FileBackend(f));
  const a = ev(); s.put(a, { now: T }); const okLen = fs.statSync(f).size;
  const b = ev(); s.put(b, { now: T }); s.be.close();
  const full = fs.readFileSync(f);
  for (let cut = okLen; cut < full.length; cut++) {
    fs.writeFileSync(f, full.subarray(0, cut));
    const be = new FileBackend(f); const r = new EventStore(be);
    assert.ok(r.has(a.id), `cut ${cut}`); assert.ok(!r.has(b.id), `cut ${cut}`);
    assert.equal(fs.statSync(f).size, okLen, 'coada parțială trunchiată'); be.close();
  }
});

test('octet corupt în mijloc ⇒ citirea se oprește la ultima înregistrare validă (fără excepție)', () => {
  const f = tmp(); const s = new EventStore(new FileBackend(f)); const a = ev(); s.put(a, { now: T }); s.put(ev(), { now: T }); s.be.close();
  const buf = fs.readFileSync(f); buf[buf.length - 20] ^= 0xff; fs.writeFileSync(f, buf);
  const r = new EventStore(new FileBackend(f)); assert.ok(r.has(a.id));
});

test('poziții: seq mai mare înlocuiește; ordine inversă ⇒ cea veche respinsă ca stale', () => {
  const s = new EventStore(new FileBackend(tmp()));
  const p1 = ev(EvType.POS, { seq: 10 }), p2 = ev(EvType.POS, { seq: 20 });
  assert.equal(s.put(p2, { now: T }), 'stored');
  assert.equal(s.put(p1, { now: T }), 'stale');
  assert.ok(s.has(p2.id) && !s.has(p1.id));
  const s2 = new EventStore(new FileBackend(tmp()));
  s2.put(p1, { now: T }); assert.equal(s2.put(p2, { now: T }), 'stored'); assert.ok(!s2.has(p1.id));
});

test('expirare: sweep șterge evenimentul; după expirare nu mai e acceptat', () => {
  const s = new EventStore(new FileBackend(tmp())); const a = ev();
  s.put(a, { now: T }); s.sweep(T + 3601); assert.ok(!s.has(a.id));
  assert.equal(s.put(ev(), { now: T + 3601 }), 'expired');
});

test('cotă: un tag străin nu poate umple stocarea; propriile evenimente nu sunt evacuate', () => {
  const s = new EventStore(new FileBackend(tmp()), { maxBytes: 2000, groupQuota: 0.5 });
  const own = ev(); s.put(own, { now: T, origin: true });
  let stored = 0; for (let i = 0; i < 20; i++) if (s.put(ev(), { now: T, isForeign: true }) === 'stored') stored++;
  assert.ok(stored < 20 && s.byTag.get(own.gtag.toString('hex')) <= 2000);
  assert.ok(s.has(own.id));
});

test('compactare: jurnalul rescris păstrează starea', () => {
  const f = tmp(); const s = new EventStore(new FileBackend(f));
  const keep = ev(); s.put(keep, { now: T });
  for (let i = 0; i < 50; i++) { const e = ev(); s.put(e, { now: T }); s.delete(e.id); }
  const before = fs.statSync(f).size; s.compact(); s.be.close();
  assert.ok(fs.statSync(f).size < before);
  const r = new EventStore(new FileBackend(f)); assert.ok(r.has(keep.id)); assert.equal(r.seen.size, 50);
});
