// Port Dart al tools/protocol-lab/src/cluster.js: rol local (membru/rezervă/releu) din HELLO-urile vecinilor, cu histerezis.
import 'dart:typed_data';

abstract final class Role { static const member = 0, backup = 1, relay = 2; }
const batteryMin = 30, batteryLow = 45, minHoldS = 60.0, margin = 1.15, stableRefS = 300, contactsRef = 10, loadRef = 200;

double scoreOf({required int battery, required int storeFree, required int load, required int contacts, required num stableS}) {
  final bat = battery == 255 ? 50 : battery;
  if (bat < batteryMin) return 0;
  final stab = (stableS / stableRefS).clamp(0, 1);
  final cap = (storeFree / 100) * (1 - (load / loadRef).clamp(0, 1));
  final cont = (contacts / contactsRef).clamp(0, 1);
  var s = 0.35 * stab + 0.25 * (bat / 100) + 0.2 * cap + 0.2 * cont;
  if (bat < batteryLow) s *= 0.5;
  return s.toDouble();
}
class Cand { final Uint8List eph; final double score; final int role, battery; final bool isSelf;
  Cand(this.eph, this.score, this.role, this.battery, [this.isSelf = false]); }
int _cmpBytes(Uint8List a, Uint8List b) { for (var i = 0; i < a.length && i < b.length; i++) { if (a[i] != b[i]) return a[i] - b[i]; } return a.length - b.length; }
int _cmp(Cand a, Cand b) { final d = b.score.compareTo(a.score); return d != 0 ? d : _cmpBytes(a.eph, b.eph); }

int decideRole({required Cand self, required List<Cand> peers, required int current, required double since, required double now}) {
  if (now - since < minHoldS) return current;
  final selfBat = self.battery == 255 ? 50 : self.battery;
  if (selfBat < batteryMin) return Role.member;
  final me = Cand(self.eph, self.score, current, self.battery, true);
  final all = [me, ...peers.where((p) => (p.battery == 255 ? 50 : p.battery) >= batteryMin && p.score > 0)]..sort(_cmp);
  final best = all.first;
  final incs = all.where((x) => x.role == Role.relay).toList()..sort(_cmp);
  // Keep the best eligible incumbent until a successor actually advertises RELAY.
  if (current == Role.relay && incs.first.isSelf) return current;
  final relay = incs.isNotEmpty && incs.first.score * margin >= best.score ? incs.first : best;
  final rest = all.where((x) => !identical(x, relay)).toList();
  if (relay.isSelf) return Role.relay;
  if (rest.isNotEmpty && rest.first.isSelf) return Role.backup;
  return Role.member;
}
