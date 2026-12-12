import test from 'node:test';
import assert from 'node:assert/strict';
import * as C from '../src/crypto.js';
import { EvType, decodeEnvelope } from '../src/codec.js';

const T = 1_800_000_000;
const ids = [1, 2, 3, 4].map((i) => C.newIdentity(Buffer.alloc(32, i)));
const [A, F, X, R] = ids; // X = releu străin, R = membru care va fi revocat
function setup() {
  const g = C.newGroup(A, T); C.addMember(g, F); C.addMember(g, R);
  const inv = C.makeInvite(g, A);
  return { gA: C.acceptInvite(inv, A.signPub), gF: C.acceptInvite(inv, A.signPub), gR: C.acceptInvite(inv, A.signPub), other: C.newGroup(X, T) };
}
const msg = (g, me, text, extra = {}) => C.sealEvent({ g, me, type: EvType.MSG, body: C.msgBody(text), created: T + 10, ttlMin: 60, ...extra });

test('membru deschide; releu fără cheie ⇒ NO_KEY; textul nu apare în clar', () => {
  const { gA, gF, other } = setup();
  const raw = msg(gA, A, 'secret-sintetic');
  const o = C.openEvent(raw, [gF], T + 20);
  assert.equal(o.body.toString(), 'secret-sintetic');
  assert.ok(o.senderId.equals(A.memberId));
  assert.throws(() => C.openEvent(raw, [other], T + 20), { code: 'NO_KEY' });
  assert.ok(!raw.includes(Buffer.from('secret-sintetic')));
});

test('orice octet modificat în plic ⇒ respins (header = AAD, ct autentificat)', () => {
  const { gA, gF } = setup();
  const raw = msg(gA, A, 'x');
  for (let i = 0; i < raw.length; i++) {
    const b = Buffer.from(raw); b[i] ^= 0x01;
    assert.throws(() => C.openEvent(b, [gF], T + 20), (e) => !!e.code || e.name === 'CodecError', `octet ${i}`);
  }
});

test('expirat ⇒ EXPIRED; membru necunoscut cu cheia grupului ⇒ UNKNOWN_SENDER', () => {
  const { gA, gF } = setup();
  assert.throws(() => C.openEvent(msg(gA, A, 'x'), [gF], T + 10 + 3601), { code: 'EXPIRED' });
  const intruder = C.newIdentity(Buffer.alloc(32, 9)); // a obținut cheia (ex. QR scurs), dar nu e în roster
  assert.throws(() => C.openEvent(msg(gA, intruder, 'x'), [gF], T + 20), { code: 'UNKNOWN_SENDER' });
});

test('membru care semnează în numele altuia ⇒ BAD_SIG', () => {
  const { gA, gF } = setup();
  const fake = { ...R, memberId: A.memberId }; // R pretinde că e A
  assert.throws(() => C.openEvent(msg(gA, fake, 'x'), [gF], T + 20), { code: 'BAD_SIG' });
});

test('revocare + rotație: R nu poate citi epoca nouă; mesajele noi ale lui R sunt respinse', () => {
  const { gA, gF, gR } = setup();
  const { body } = C.buildKeyRotation(gA, A, [R.memberId], T + 100);
  const rot = C.sealEvent({ g: gA, me: A, type: EvType.KEYROT, body, created: T + 100, ttlMin: 1440 });
  C.applyKeyRotation(gA, A, { senderId: A.memberId, body });
  assert.equal(C.applyKeyRotation(gF, F, C.openEvent(rot, [gF], T + 101)), true);
  assert.equal(gF.cur, 2);
  assert.equal(C.applyKeyRotation(gR, R, C.openEvent(rot, [gR], T + 101)), false);
  assert.ok(gR.selfRevoked);
  const after = C.sealEvent({ g: gA, me: A, type: EvType.MSG, body: C.msgBody('dupa-revocare'), created: T + 200, ttlMin: 60 });
  assert.equal(C.openEvent(after, [gF], T + 201).body.toString(), 'dupa-revocare');
  assert.throws(() => C.openEvent(after, [gR], T + 201), { code: 'NO_KEY' });
  const fromR = C.sealEvent({ g: gR, me: R, type: EvType.MSG, body: C.msgBody('r'), created: T + 300, ttlMin: 60 });
  assert.throws(() => C.openEvent(fromR, [gF], T + 301), { code: 'REVOKED' });
  // reluarea aceleiași rotații nu schimbă nimic
  assert.equal(C.applyKeyRotation(gF, F, C.openEvent(rot, [gF], T + 102)), false);
});

test('KEYROT de la non-admin ⇒ NOT_ADMIN', () => {
  const { gA, gF } = setup();
  const { body } = C.buildKeyRotation(gF, F, [R.memberId], T + 100);
  const rot = C.sealEvent({ g: gF, me: F, type: EvType.KEYROT, body, created: T + 100, ttlMin: 60 });
  assert.throws(() => C.applyKeyRotation(gA, A, C.openEvent(rot, [gA], T + 101)), { code: 'NOT_ADMIN' });
});

test('invitație modificată sau de la alt admin ⇒ respinsă', () => {
  const g = C.newGroup(A, T); const inv = C.makeInvite(g, A);
  const b = Buffer.from(inv); b[30] ^= 1; assert.throws(() => C.acceptInvite(b), { code: 'BAD_INVITE' });
  assert.throws(() => C.acceptInvite(inv, F.signPub), { code: 'BAD_INVITE' });
});

test('limite: 280 de caractere acceptate, 281 respinse; text multi-octet sub 1024 B', () => {
  assert.equal(C.msgBody('a'.repeat(280)).length, 280);
  assert.throws(() => C.msgBody('a'.repeat(281)), { code: 'TOO_LONG' });
  assert.ok(C.msgBody('ă'.repeat(280)).length <= 1024);
});

test('taguri și sloturi se schimbă zilnic (legabilitate limitată la o zi pentru un străin)', () => {
  const { gA } = setup(); const k = C.curKey(gA);
  assert.ok(!C.groupTag(k, 100).equals(C.groupTag(k, 101)));
  assert.ok(!C.slotOf(k, A.memberId, 100).equals(C.slotOf(k, A.memberId, 101)));
  const e = decodeEnvelope(C.sealEvent({ g: gA, me: A, type: EvType.POS, body: C.posBody(0, 0, 1), created: T, ttlMin: 30, seq: 1 }));
  assert.ok(e.slot.equals(C.slotOf(k, A.memberId, C.dayOf(T))));
});
