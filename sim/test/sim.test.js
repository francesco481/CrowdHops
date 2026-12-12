import test from 'node:test';
import assert from 'node:assert/strict';
import { randomBytes, randomUUID } from 'node:crypto';
import { encryptPosition, decryptPosition } from '../src/crypto.js';
import { Network, FakeTransport } from '../src/network.js';
import { VirtualNode } from '../src/node.js';

test('positions folosește nonce nou și autentifică ID-ul și conținutul', () => {
  const key = randomBytes(32);
  const id = randomUUID();
  const p = { name: 'Ștefan' };
  const doc = encryptPosition(id, p, key);
  assert.deepEqual(Object.keys(doc), ['_id', 'v', 'blob']);
  assert.deepEqual(decryptPosition(doc, key), p);
  assert.notEqual(doc.blob, encryptPosition(id, p, key).blob);
  const bytes = Buffer.from(doc.blob, 'base64');
  bytes[12] ^= 1;
  for (const change of [{ _id: randomUUID() }, { blob: bytes.toString('base64') },
    { v: 2 }, { blob: '!' }]) {
    assert.equal(decryptPosition({ ...doc, ...change }, key), undefined);
  }
  assert.equal(decryptPosition(doc, randomBytes(32)), undefined);
});

function chain() {
  const network = new Network();
  const key = randomBytes(32);
  const a = new VirtualNode('Ana', key, new FakeTransport(network));
  const b = new VirtualNode('B', randomBytes(32), new FakeTransport(network));
  const c = new VirtualNode('C', key, new FakeTransport(network));
  network.connect(a.transport, b.transport);
  network.connect(b.transport, c.transport);
  return { a, b, c, network, key };
}

test('A → B → C depinde de releu, B nu poate citi poziția', () => {
  const { a, b, c } = chain();
  const t = Date.now() - 10;
  a.send(44, 26, t);
  assert.equal(b.received, 1);
  assert.equal(b.positions.size, 0);
  assert.equal(c.positions.get(a.id).sim, true);
  b.transport.online = false;
  a.send(45, 26, t + 1);
  assert.equal(c.received, 1);
  assert.equal(c.positions.get(a.id).lat, 44);
  b.transport.online = true;
  a.send(46, 26, t + 2);
  assert.equal(c.positions.get(a.id).lat, 46);
});

test('ignoră poziții vechi, invalide sau cu peste două minute în viitor', () => {
  const { a, c, key } = chain();
  const t = Date.now();
  a.send(44, 26, t);
  a.send(45, 26, t - 1);
  const p = c.positions.get(a.id);
  assert.equal(p.lat, 44);
  for (const change of [{ ts: t + 180000 }, { ts: t + 1, lat: 100 }]) {
    a.transport.publish('positions', encryptPosition(a.id, { ...p, ...change }, key));
  }
  assert.equal(c.positions.get(a.id).ts, t);
});

test('o buclă în rețea nu dublează mesajele', () => {
  const { a, b, c, network } = chain();
  network.connect(a.transport, c.transport);
  c.send(44, 26);
  assert.equal(a.received, 1);
  assert.equal(b.received, 1);
  assert.equal(c.received, 0);
});
