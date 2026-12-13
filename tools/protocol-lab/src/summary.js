// Rezumat compact al evenimentelor deținute.
// 1) Bloom (probabilist): peer-ul trimite ce NU apare în filtru. Fals pozitiv ⇒ un eveniment poate fi ascuns.
// 2) Amprente exacte pe 16 bucket-uri (după primul nibble al ID-ului): count + XOR(id[0..8]).
//    După transfer, o amprentă diferită ⇒ IDSREQ pentru acel bucket ⇒ listă exactă de ID-uri ⇒ nimic ascuns.
// ID-urile sunt aleatoare (128 biți), deci nu depindem de numere de secvență: golurile nu contează.
import { LIMITS, SEG_OVERHEAD } from './codec.js';

// A queued SUMMARY can outlive MTU negotiation. Reserve the full tag list
// and 12-byte header before hashing. Never truncate a completed filter.
const wireBloomLimit = 64 * (LIMITS.MIN_MTU - SEG_OVERHEAD) - 12 - 8 * LIMITS.MAX_TAGS;
export const BLOOM_BITS_PER_ITEM = 10, BLOOM_K = 7;

export function bloomPositions(id, mBits, k) {
  const h1 = id.readUInt32BE(0), h2 = id.readUInt32BE(4) | 1; const out = [];
  for (let i = 0; i < k; i++) out.push(((h1 + Math.imul(i, h2)) >>> 0) % mBits);
  return out;
}
export function buildBloom(ids, bitsPerItem = BLOOM_BITS_PER_ITEM, k = BLOOM_K) {
  if (ids.length === 0) return { bloom: Buffer.alloc(0), k };
  const bytes = Math.min(wireBloomLimit, LIMITS.MAX_BLOOM, Math.max(8, Math.ceil((ids.length * bitsPerItem) / 8)));
  const b = Buffer.alloc(bytes); const m = bytes * 8;
  for (const id of ids) for (const p of bloomPositions(id, m, k)) b[p >> 3] |= 1 << (p & 7);
  return { bloom: b, k };
}
export function bloomHas(bloom, k, id) {
  if (bloom.length === 0) return false;
  const m = bloom.length * 8;
  return bloomPositions(id, m, k).every((p) => bloom[p >> 3] & (1 << (p & 7)));
}

export const bucketOf = (id) => id[0] >> 4;
export function buildBuckets(ids) {
  const out = Array.from({ length: LIMITS.BUCKETS }, () => ({ count: 0, fp: Buffer.alloc(8) }));
  for (const id of ids) {
    const b = out[bucketOf(id)]; b.count = Math.min(0xffff, b.count + 1);
    for (let i = 0; i < 8; i++) b.fp[i] ^= id[i];
  }
  return out;
}
export function diffBuckets(a, b) {
  let mask = 0;
  for (let i = 0; i < LIMITS.BUCKETS; i++) if (a[i].count !== b[i].count || !a[i].fp.equals(b[i].fp)) mask |= 1 << i;
  return mask;
}
