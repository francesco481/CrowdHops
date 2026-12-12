// Vectori de compatibilitate (sintetici, doar pentru teste). Format: cheie=valoare hex, un rând per cheie.
//   node scenarios/vectors.js                 → scrie vectors/v1.txt
//   node scenarios/vectors.js --check <fișier> → verifică plicul sigilat de altă implementare (cheia sealed_envelope)
import fs from 'node:fs';
import * as C from '../src/crypto.js';
import { EvType, decodeEnvelope, encodeFrame, fragment, FrType } from '../src/codec.js';
import { buildBloom } from '../src/summary.js';

const T = 1_800_000_000;
const seedA = Buffer.alloc(32, 0xa1);
const A = C.newIdentity(seedA);
const epochKey = Buffer.alloc(32, 0x42);
const g = { gid: Buffer.alloc(16, 0x07), admin: A.signPub, cur: 1, epochs: new Map([[1, { key: epochKey, start: T }]]), members: new Map() };
C.addMember(g, A);
const signSeed = A.signPriv.export({ format: 'der', type: 'pkcs8' }).subarray(-32);

const msgId = Buffer.from('00112233445566778899aabbccddeeff', 'hex');
const text = 'Salut sintetic din vectorul v1 – ă î ș ț 🚀';
const msgEnv = C.sealEvent({ g, me: A, type: EvType.MSG, body: C.msgBody(text), created: T, ttlMin: 360, id: msgId });
const posId = Buffer.alloc(16, 0x5a);
const posBody = C.posBody(1.2345678, -2.3456789, 15);
const posEnv = C.sealEvent({ g, me: A, type: EvType.POS, body: posBody, created: T + 5, ttlMin: 30, seq: T + 5, id: posId });
const frames = fragment(msgId, msgEnv, 8).map(encodeFrame);
const hello = encodeFrame({ t: FrType.HELLO, verMin: 1, verMax: 1, caps: 7, eph: Buffer.alloc(8, 0xe1), mtu: 180, kbps: 160, battery: 77, storeFree: 90, load: 2, contacts: 5, stableS: 300, role: 1 });
const { bloom, k } = buildBloom([msgId, posId]);
const summary = encodeFrame({ t: FrType.SUMMARY, flags: 2, tags: [C.groupTag(epochKey, C.dayOf(T))], held: 2, k, bloom, buckets: [] });
// Intrări pentru sigilarea de către cealaltă implementare (Java trebuie să producă exact sealed_expected: Ed25519 e determinist)
const id2 = Buffer.alloc(16, 0x2b), text2 = 'Raspuns sintetic de la alta implementare';
const sealedExpected = C.sealEvent({ g, me: A, type: EvType.MSG, body: C.msgBody(text2), created: T + 60, ttlMin: 360, id: id2 });

const V = {
  epoch_key: epochKey, gid: g.gid, created: T, day: C.dayOf(T),
  sender_sign_seed: signSeed, sender_sign_pub: A.signPub, sender_member_id: A.memberId,
  msg_id: msgId, msg_text_utf8: Buffer.from(text), msg_ttl_min: 360, msg_envelope: msgEnv, msg_gtag: C.groupTag(epochKey, C.dayOf(T)),
  pos_id: posId, pos_seq: T + 5, pos_created: T + 5, pos_body: posBody, pos_envelope: posEnv, pos_slot: C.slotOf(epochKey, A.memberId, C.dayOf(T + 5)),
  data_frames: frames, hello_frame: hello, summary_frame: summary,
  seal_id: id2, seal_text_utf8: Buffer.from(text2), seal_created: T + 60, seal_ttl_min: 360, sealed_expected: sealedExpected,
};
const fmt = (v) => Buffer.isBuffer(v) ? v.toString('hex') : Array.isArray(v) ? v.map(fmt).join(',') : String(v);

if (process.argv[2] === '--check') {
  const kv = Object.fromEntries(fs.readFileSync(process.argv[3], 'utf8').split('\n').filter((l) => l.includes('=')).map((l) => l.split('=')));
  const raw = Buffer.from(kv.sealed_envelope, 'hex');
  const o = C.openEvent(raw, [g], T + 61);
  const ok = o.body.toString() === text2 && decodeEnvelope(raw).id.equals(id2);
  console.log(`deschis de Node: ${ok ? 'OK' : 'FAIL'} · identic cu sealed_expected: ${raw.equals(sealedExpected) ? 'da' : 'nu (normal pentru semnături randomizate)'}`);
  process.exit(ok ? 0 : 1);
}
const out = ['# Vectori sintetici protocol v1 — NU sunt chei reale', ...Object.entries(V).map(([k2, v]) => `${k2}=${fmt(v)}`)].join('\n') + '\n';
fs.writeFileSync(new URL('../vectors/v1.txt', import.meta.url), out);
console.log(`vectors/v1.txt scris (${Object.keys(V).length} chei, plic MSG ${msgEnv.length} B, ${frames.length} fragmente)`);
