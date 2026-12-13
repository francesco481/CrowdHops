// Politica de cluster: fiecare nod decide LOCAL, din HELLO-urile vecinilor direcți, dacă este releu, rezervă sau membru.
// Nu există coordonator global: partițiile pot avea relee concurente, iar la reunire histerezisul le reduce fără pierderi.
// Rolul nu dă drept de citire. Releul doar acceptă și cară evenimente străine (cifrate).
export const Role = Object.freeze({ MEMBER: 0, BACKUP: 1, RELAY: 2 });
export const POLICY = Object.freeze({
  batteryMin: 30,      // sub 30%: neeligibil
  batteryLow: 45,      // sub 45%: scor înjumătățit
  minHoldS: 60,        // timp minim între schimbări de rol
  margin: 1.15,        // un releu existent e înlocuit doar de un candidat cu scor >15% mai mare
  stableRefS: 300, contactsRef: 10, loadRef: 200,
  w: { stability: 0.35, battery: 0.25, capacity: 0.2, contacts: 0.2 },
});

export function scoreOf(h, P = POLICY) {
  const bat = h.battery === 255 ? 50 : h.battery;
  if (bat < P.batteryMin) return 0;
  const stab = Math.min(1, h.stableS / P.stableRefS);
  const cap = (h.storeFree / 100) * (1 - Math.min(1, h.load / P.loadRef));
  const cont = Math.min(1, h.contacts / P.contactsRef);
  let s = P.w.stability * stab + P.w.battery * (bat / 100) + P.w.capacity * cap + P.w.contacts * cont;
  if (bat < P.batteryLow) s *= 0.5;
  return s;
}

const cmp = (a, b) => (b.score - a.score) || Buffer.compare(a.eph, b.eph); // departajare deterministă

export function decideRole({ self, peers, current, since, now, P = POLICY }) {
  if (now - since < P.minHoldS) return current;
  const selfBat = self.battery === 255 ? 50 : self.battery;
  if (selfBat < P.batteryMin) return Role.MEMBER;
  const me = { ...self, role: current, isSelf: true };
  const all = [me, ...peers.filter((p) => (p.battery === 255 ? 50 : p.battery) >= P.batteryMin && p.score > 0)].sort(cmp);
  const best = all[0];
  const inc = all.filter((x) => x.role === Role.RELAY).sort(cmp)[0];
  // Keep the best eligible incumbent until a successor actually advertises RELAY.
  if (current === Role.RELAY && inc?.isSelf) return current;
  const relay = inc && inc.score * P.margin >= best.score ? inc : best;
  const backup = all.filter((x) => x !== relay)[0];
  if (relay.isSelf) return Role.RELAY;
  if (backup?.isSelf) return Role.BACKUP;
  return Role.MEMBER;
}
