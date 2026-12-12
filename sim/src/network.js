// Rețea în memorie, cu legături bidirecționale explicite.
export class Network {
  #links = new Map();

  connect(a, b) {
    for (const [from, to] of [[a, b], [b, a]]) {
      if (!this.#links.has(from)) this.#links.set(from, new Set());
      this.#links.get(from).add(to);
    }
  }

  broadcast(source, collection, doc) {
    const reached = new Set([source]);
    // Set iterează și nodurile adăugate pe parcurs. Fiecare primește o singură dată.
    for (const node of reached) {
      for (const peer of this.#links.get(node) ?? []) {
        if (reached.has(peer) || !peer.online) continue;
        reached.add(peer);
        peer.receive(collection, doc);
      }
    }
  }
}

export class FakeTransport {
  online = true;
  #listeners = new Map();

  constructor(network) {
    this.network = network;
  }

  subscribe(collection, listener) {
    this.#listeners.set(collection, listener);
  }

  publish(collection, doc) {
    if (!this.online) throw new Error('Nod offline');
    this.network.broadcast(this, collection, Object.freeze({ ...doc }));
  }

  receive(collection, doc) {
    this.#listeners.get(collection)?.(doc);
  }
}
