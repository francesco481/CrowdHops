import { randomUUID } from 'node:crypto';
import { encryptPosition, decryptPosition } from './crypto.js';

function valid(p, now) {
  return typeof p?.name === 'string' && Number.isSafeInteger(p.ts) &&
    p.ts <= now + 120_000 && Number.isFinite(p.lat) && Math.abs(p.lat) <= 90 &&
    Number.isFinite(p.lon) && Math.abs(p.lon) <= 180 &&
    Number.isFinite(p.acc) && p.acc >= 0 && Number.isFinite(p.bat) &&
    p.bat >= 0 && p.bat <= 100 && ['ok', 'help'].includes(p.flag) &&
    typeof p.sim === 'boolean';
}

export class VirtualNode {
  id = randomUUID();
  positions = new Map();
  received = 0;
  #key;

  constructor(name, key, transport) {
    this.name = name;
    this.#key = key;
    this.transport = transport;
    transport.subscribe('positions', doc => {
      this.received++;
      const p = decryptPosition(doc, this.#key);
      if (!valid(p, Date.now())) return;
      const previous = this.positions.get(doc._id);
      if (!previous || p.ts > previous.ts) this.positions.set(doc._id, p);
    });
  }

  send(lat, lon, ts = Date.now()) {
    const p = { name: this.name, lat, lon, acc: 8, ts, bat: 80, flag: 'ok', sim: true };
    if (!valid(p, Date.now())) throw new RangeError('Poziție invalidă');
    return this.transport.publish('positions', encryptPosition(this.id, p, this.#key));
  }
}
