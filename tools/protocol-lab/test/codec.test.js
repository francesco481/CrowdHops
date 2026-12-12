import test from 'node:test';
import assert from 'node:assert/strict';
import { encodeFrame, decodeFrame, decodeEnvelope, FrType, EvType, LIMITS, fragment, CodecError } from '../src/codec.js';
import * as C from '../src/crypto.js';
import { mulberry32 } from '../src/sim/sim.js';

const id = Buffer.alloc(16, 0xab), tag = Buffer.alloc(8, 0x11);
const frames = [
  { t: FrType.HELLO, verMin: 1, verMax: 1, caps: 7, eph: Buffer.alloc(8, 1), mtu: 180, kbps: 160, battery: 80, storeFree: 90, load: 3, contacts: 4, stableS: 120, role: 2 },
  { t: FrType.SUMMARY, flags: 3, tags: [tag], held: 2, k: 7, bloom: Buffer.alloc(8, 0x55), buckets: [] },
  { t: FrType.SUMMARY, flags: 4, tags: [], held: 2, cutoff: 1800000000, k: 0, bloom: Buffer.alloc(0), buckets: Array.from({ length: 16 }, (_, i) => ({ count: i, fp: Buffer.alloc(8, i) })) },
  { t: FrType.REQ, items: [{ id, have: 0b101 }] },
  { t: FrType.ACK, kind: 1, ids: [id] },
  { t: FrType.CANCEL, reason: 2, ids: [id, id] },
  { t: FrType.IDSREQ, mask: 0x8001 },
  { t: FrType.IDS, bucket: 10, last: true, ids: [id] },
  { t: FrType.INV, items: [{ id, gtag: tag, type: 1 }] },
  { t: FrType.SEG, seq: 9, idx: 0, cnt: 2, bytes: Buffer.from('abc') },
];

test('cadre: encode/decode identic pentru fiecare tip', () => {
  for (const f of frames) assert.deepEqual(decodeFrame(encodeFrame(f)), f);
});

test('cadre: trunchiere, octeți în plus, versiune și tip necunoscut ⇒ CodecError', () => {
  for (const f of frames) {
    const b = encodeFrame(f);
    // SEG are coadă variabilă: trunchierea după antet nu e detectabilă la nivel de cadru; cadrul reasamblat va eșua.
    const hdrOnly = f.t === FrType.SEG ? 7 : b.length;
    for (let n = 0; n < hdrOnly; n++) assert.throws(() => decodeFrame(b.subarray(0, n)), CodecError, `tip ${f.t} trunchiat la ${n}`);
    if (f.t !== FrType.SEG) assert.throws(() => decodeFrame(Buffer.concat([b, Buffer.from([0])])), CodecError);
    const v = Buffer.from(b); v[0] = 2; assert.throws(() => decodeFrame(v), CodecError);
  }
  assert.throws(() => decodeFrame(Buffer.from([1, 0x77])), CodecError);
});

test('DATA: fragmente canonice de 128 B, lungimi validate', () => {
  const env = Buffer.alloc(300, 7);
  const fr = fragment(id, env, 8);
  assert.equal(fr.length, 3);
  assert.deepEqual(fr.map((f) => f.chunk.length), [128, 128, 44]);
  const enc = fr.map(encodeFrame);
  assert.deepEqual(decodeFrame(enc[2]).chunk, env.subarray(256));
  const bad = Buffer.from(enc[0]).subarray(0, enc[0].length - 1);       // fragment intermediar scurt
  assert.throws(() => decodeFrame(bad), CodecError);
  assert.equal(fragment(id, env, 8, 0b011).length, 1);                   // doar fragmentul lipsă
  assert.throws(() => fragment(id, Buffer.alloc(LIMITS.FRAG * 17), 8), CodecError);
});

test('plic: header imuabil, POS cere slot, flag rezervat respins', () => {
  const me = C.newIdentity(Buffer.alloc(32, 1)); const g = C.newGroup(me, 1_800_000_000, (n) => Buffer.alloc(n, 3));
  const raw = C.sealEvent({ g, me, type: EvType.POS, body: C.posBody(1, 2, 3), created: 1_800_000_000, ttlMin: 30, seq: 5, id });
  const e = decodeEnvelope(raw);
  assert.equal(e.seq, 5); assert.ok(e.slot);
  const r = Buffer.from(raw); r[2] = 0x80; assert.throws(() => decodeEnvelope(r), CodecError);
  const p = Buffer.from(raw); p[2] = 0; assert.throws(() => decodeEnvelope(p), CodecError); // POS fără slot
});

test('fuzz: 20k cadre aleatoare și mutate nu aruncă altceva decât CodecError', () => {
  const rnd = mulberry32(42);
  const pool = frames.map(encodeFrame);
  for (let i = 0; i < 20000; i++) {
    let b;
    if (i % 2) { b = Buffer.from(pool[i % pool.length]); const k = 1 + Math.floor(rnd() * 3); for (let j = 0; j < k; j++) b[Math.floor(rnd() * b.length)] = Math.floor(rnd() * 256); }
    else { b = Buffer.alloc(Math.floor(rnd() * 64)); for (let j = 0; j < b.length; j++) b[j] = Math.floor(rnd() * 256); if (b.length) b[0] = 1; }
    try { decodeFrame(b); } catch (e) { assert.ok(e instanceof CodecError, e.stack); }
  }
});
