import { randomBytes } from 'node:crypto';
import { Network, FakeTransport } from './network.js';
import { VirtualNode } from './node.js';

const network = new Network();
const group = randomBytes(32);
const a = new VirtualNode('Ana', group, new FakeTransport(network));
const b = new VirtualNode('Releu', randomBytes(32), new FakeTransport(network));
const c = new VirtualNode('Andra', group, new FakeTransport(network));
network.connect(a.transport, b.transport);
network.connect(b.transport, c.transport);

console.log('Simulare locală A → B → C, fără Ditto. B are altă cheie.');
const start = Date.now() - 10_000;
for (const [i, online] of [true, false, true].entries()) {
  b.transport.online = online;
  const lat = 44.4268 + i * 0.0001;
  a.send(lat, 26.1025, start + i * 5000);
  const last = c.positions.get(a.id);
  console.log(`B ${online ? 'pornit' : 'oprit '} | A trimite ${lat.toFixed(4)} | C vede ${last.lat.toFixed(4)} | ${last.lat === lat ? 'actualizat' : 'ultima poziție cunoscută'}`);
}
console.log(`B a primit ${b.received} documente și a decriptat ${b.positions.size} poziții distincte.`);
