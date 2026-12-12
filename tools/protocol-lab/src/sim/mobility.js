// Mobilitate sintetică de festival (determinista per sămânță). Nu modelează un loc real.
// 8 zone de interes (POI); grupuri de prieteni se mută împreună (p=0.8) sau individual; raza radio 25 m;
// fiecare telefon menține cel mult K conexiuni directe (vizibil ≠ conectat).
export const POIS = [[100, 100], [300, 80], [520, 120], [80, 320], [300, 300], [520, 320], [150, 520], [450, 520]];

export class Mobility {
  constructor({ n, groupSize = 6, rand, range = 25, maxDeg = 6, speed = 1.2, spread = 15, followP = 0.8 }) {
    this.rand = rand; this.range = range; this.maxDeg = maxDeg; this.speed = speed; this.spread = spread; this.followP = followP;
    this.groups = []; this.nodes = [];
    const nG = Math.ceil(n / groupSize);
    for (let g = 0; g < nG; g++) this.groups.push({ poi: Math.floor(rand() * POIS.length), next: 60 + rand() * 340 });
    for (let i = 0; i < n; i++) {
      const g = Math.floor(i / groupSize); const p = this.#spot(this.groups[g].poi);
      this.nodes.push({ i, g, x: p[0], y: p[1], tx: p[0], ty: p[1], solo: false });
    }
  }
  #spot(poi) { const [cx, cy] = POIS[poi]; const a = this.rand() * 2 * Math.PI, r = Math.sqrt(this.rand()) * this.spread; return [cx + r * Math.cos(a), cy + r * Math.sin(a)]; }
  step(t, dt) {
    for (const g of this.groups) if (t >= g.next) {
      let np = Math.floor(this.rand() * (POIS.length - 1)); if (np >= g.poi) np++;
      g.poi = np; g.next = t + 120 + this.rand() * 480; g.moved = true;
    }
    for (const nd of this.nodes) {
      const g = this.groups[nd.g];
      if (g.moved) {
        let poi = g.poi; nd.solo = this.rand() > this.followP;
        if (nd.solo) { poi = Math.floor(this.rand() * POIS.length); }
        [nd.tx, nd.ty] = this.#spot(poi);
      }
      const dx = nd.tx - nd.x, dy = nd.ty - nd.y, d = Math.hypot(dx, dy), s = this.speed * dt;
      if (d <= s) { nd.x = nd.tx; nd.y = nd.ty; } else { nd.x += (dx / d) * s; nd.y += (dy / d) * s; }
    }
    for (const g of this.groups) g.moved = false;
  }
  // Legături: păstrează cele existente încă în rază (histerezis 10%), apoi completează greedy cu cei mai apropiați.
  links(current) {
    const R = this.range, cell = new Map(), key = (cx, cy) => cx * 100003 + cy;
    for (const nd of this.nodes) { const k = key(Math.floor(nd.x / R), Math.floor(nd.y / R)); (cell.get(k) ?? cell.set(k, []).get(k)).push(nd); }
    const deg = new Array(this.nodes.length).fill(0); const out = [];
    const d2 = (a, b) => (a.x - b.x) ** 2 + (a.y - b.y) ** 2;
    for (const [a, b] of current) {
      const A = this.nodes[a], B = this.nodes[b];
      if (d2(A, B) <= (R * 1.1) ** 2 && deg[a] < this.maxDeg && deg[b] < this.maxDeg) { out.push([a, b]); deg[a]++; deg[b]++; }
    }
    const have = new Set(out.map(([a, b]) => a * 1e6 + b));
    for (const nd of this.nodes) {
      if (deg[nd.i] >= this.maxDeg) continue;
      const cx = Math.floor(nd.x / R), cy = Math.floor(nd.y / R); const cand = [];
      for (let ix = -1; ix <= 1; ix++) for (let iy = -1; iy <= 1; iy++) for (const o of cell.get(key(cx + ix, cy + iy)) ?? []) {
        if (o.i <= nd.i) continue; const dd = d2(nd, o); if (dd <= R * R) cand.push([dd, o.i]);
      }
      cand.sort((p, q) => p[0] - q[0] || p[1] - q[1]);
      for (const [, j] of cand) {
        if (deg[nd.i] >= this.maxDeg) break;
        if (deg[j] >= this.maxDeg || have.has(nd.i * 1e6 + j)) continue;
        out.push([nd.i, j]); have.add(nd.i * 1e6 + j); deg[nd.i]++; deg[j]++;
      }
    }
    return out;
  }
}
