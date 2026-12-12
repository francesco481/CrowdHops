// Port Dart al tools/protocol-lab/src/sim/sim.js și six.js (simulator determinist, SIMULARE). Criptografie reală.
import 'dart:math' as math;
import 'dart:typed_data';
import 'crypto.dart';
import 'node.dart';
import 'store.dart';

const kT0 = 1800000000;
double Function() mulberry32(int seed) {
  var a = seed & 0xffffffff;
  return () {
    a = (a + 0x6d2b79f5) & 0xffffffff; var t = a;
    int imul(int x, int y) => (x * y) & 0xffffffff;
    t = imul(t ^ (t >> 15), t | 1); t ^= (t + imul(t ^ (t >> 7), t | 61)) & 0xffffffff;
    return ((t ^ (t >> 14)) & 0xffffffff) / 4294967296;
  };
}
Uint8List Function(int) rngBytes(double Function() r) => (n) => Uint8List.fromList([for (var i = 0; i < n; i++) (r() * 256).floor()]);

class SimRec { final String name; final Identity me; final int cluster; final MemBackend backend = MemBackend(); final Map<String, num> env; late MeshNode node;
  SimRec(this.name, this.me, this.cluster, this.env); }

class World {
  final double Function() rand; double t = 0; final double dt; final int linkBps, nodeBps, frameOverhead; final double loss; final String mode;
  final nodes = <String, SimRec>{}; final links = <String, List<String>>{}; final down = <String>{}; final bpsOverride = <String, int>{}; final credit = <String, double>{};
  final published = <String, ({double t, int type, int seq})>{}; final display = <Map<String, dynamic>>[]; final displaySeen = <String>{};
  int dupDisplay = 0, posReversal = 0, bytesLocal = 0, bytesInter = 0, lost = 0; final lastPosSeq = <String, int>{};
  void Function(MeshNode, Map<String, dynamic>)? onDisplayExtra;
  World({int seed = 1, this.dt = 0.25, this.linkBps = 20000, this.nodeBps = 30000, this.loss = 0, this.frameOverhead = 7, this.mode = 'cluster'}) : rand = mulberry32(seed);
  double now() => kT0 + t;
  MeshNode node(String n) => nodes[n]!.node;
  String key(String a, String b) => a.compareTo(b) < 0 ? '$a|$b' : '$b|$a';

  MeshNode addNode(String name, {required Identity me, required List<Group> groups, required int cluster, Map<String, num> env = const {}}) {
    final r = SimRec(name, me, cluster, env); nodes[name] = r; r.node = _mk(r, groups); return r.node;
  }
  MeshNode _mk(SimRec r, List<Group> groups) => MeshNode(name: r.name, me: r.me, groups: groups, backend: r.backend, nowFn: now, rng: rngBytes(rand),
      opts: MeshOptions(mode: mode), env: r.env,
      hooks: Hooks()
        ..onPublish = ((n, e) { published[hex(e.id)] = (t: t, type: e.type, seq: e.seq); })
        ..onDisplay = _onDisplay);
  void _onDisplay(MeshNode n, Map<String, dynamic> ev) {
    if (!displaySeen.add('${n.name}|${ev['id']}')) { dupDisplay++; return; }
    if (ev['type'] == 'pos') { final k = '${n.name}|${ev['from']}'; final last = lastPosSeq[k] ?? -1; if ((ev['seq'] as int) < last) posReversal++; lastPosSeq[k] = math.max(last, ev['seq'] as int); }
    display.add({'node': n.name, 'id': ev['id'], 'type': ev['type'], 't': t});
    onDisplayExtra?.call(n, ev);
  }
  void _dropLinks(String name) { for (final k in links.keys.toList()) { final p = links[k]!; if (p.contains(name)) unlink(p[0], p[1]); } }
  MeshNode restart(String name) { final r = nodes[name]!; _dropLinks(name); r.backend.reopen(); r.node = _mk(r, const []); return r.node; }
  void kill(String name) { _dropLinks(name); down.add(name); }
  MeshNode revive(String name) { down.remove(name); return restart(name); }
  void link(String a, String b) { final k = key(a, b); if (links.containsKey(k) || down.contains(a) || down.contains(b)) return; links[k] = [a, b]; node(a).linkUp(b); node(b).linkUp(a); }
  void unlink(String a, String b) { if (links.remove(key(a, b)) == null) return; node(a).linkDown(b); node(b).linkDown(a); }
  void setLinks(List<List<String>> pairs) {
    final want = pairs.map((p) => key(p[0], p[1])).toSet();
    for (final k in links.keys.toList()) { if (!want.contains(k)) { final p = links[k]!; unlink(p[0], p[1]); } }
    for (final p in pairs) { link(p[0], p[1]); }
  }
  Future<void> step() async {
    t = ((t + dt) * 1000).round() / 1000;
    final deg = <String, int>{}; for (final l in links.values) { for (final x in l) { deg[x] = (deg[x] ?? 0) + 1; } }
    var order = links.values.toList(); if ((t / dt).floor() % 2 == 1) order = order.reversed.toList();
    for (final l in order) {
      for (final d in [[l[0], l[1]], [l[1], l[0]]]) {
        final x = d[0], y = d[1]; if (!links.containsKey(key(x, y))) break;
        final rate = math.min((bpsOverride[key(x, y)] ?? linkBps).toDouble(), nodeBps / deg[x]!);
        final c = math.min(rate, (credit['$x>$y'] ?? 0) + rate * dt);
        final frames = node(x).pull(y, c.floor());
        credit['$x>$y'] = c - frames.fold(0, (a, f) => a + f.length);
        final inter = nodes[x]!.cluster != nodes[y]!.cluster;
        for (final f in frames) {
          final b = f.length + frameOverhead; if (inter) { bytesInter += b; } else { bytesLocal += b; }
          if (loss > 0 && rand() < loss) { lost++; continue; }
          if (!links.containsKey(key(x, y))) break;
          await node(y).receive(x, f);
        }
      }
    }
    if ((t - t.round()).abs() < 1e-9) { for (final e in nodes.entries) { if (!down.contains(e.key)) await e.value.node.tick(); } }
  }
  Future<void> runUntil(double until, [Future<void> Function()? each]) async { while (t < until - 1e-9) { await step(); if (each != null) await each(); } }
  bool plaintextOnDisk(String name, String text) { final raw = nodes[name]!.backend.bytes(); final pat = L(text);
    outer: for (var i = 0; i + pat.length <= raw.length; i++) { for (var j = 0; j < pat.length; j++) { if (raw[i + j] != pat[j]) continue outer; } return true; } return false; }
}

// Șase noduri: clustere radio {A,B,C} și {D,E,F}; grupuri autorizate G1={A,F}, G2={B,C,D,E}.
const sixNames = ['A', 'B', 'C', 'D', 'E', 'F'];
const sixBattery = {'A': 60, 'B': 80, 'C': 95, 'D': 95, 'E': 70, 'F': 50};
const sixCluster = {'A': 1, 'B': 1, 'C': 1, 'D': 2, 'E': 2, 'F': 2};
final textM = 'M-sintetic: ${'abcdefghij' * 19}';
const cl1 = [['A', 'B'], ['A', 'C'], ['B', 'C']];
const cl2 = [['D', 'E'], ['D', 'F'], ['E', 'F']];

class Six { final World w; final Map<String, Identity> ids; final String g1, g2; Six(this.w, this.ids, this.g1, this.g2);
  String hexId(String n) => hex(ids[n]!.memberId); }

Future<Six> buildSix({String mode = 'cluster', int seed = 11}) async {
  final w = World(seed: seed, mode: mode);
  final ids = {for (var i = 0; i < 6; i++) sixNames[i]: await newIdentity(Uint8List(32)..fillRange(0, 32, i + 1))};
  final rnd = rngBytes(w.rand);
  final g1 = newGroup(ids['A']!, kT0, rnd); addMember(g1, ids['F']!);
  final g2 = newGroup(ids['B']!, kT0, rnd); for (final n in ['C', 'D', 'E']) { addMember(g2, ids[n]!); }
  final inv1 = await makeInvite(g1, ids['A']!), inv2 = await makeInvite(g2, ids['B']!);
  for (final n in sixNames) {
    final g = (n == 'A' || n == 'F') ? await acceptInvite(inv1, ids['A']!.signPub) : await acceptInvite(inv2, ids['B']!.signPub);
    w.addNode(n, me: ids[n]!, groups: [g], cluster: sixCluster[n]!, env: {'battery': sixBattery[n]!});
  }
  return Six(w, ids, g1.gidHex, g2.gidHex);
}
