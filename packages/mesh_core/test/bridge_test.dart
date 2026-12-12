// Port al tools/protocol-lab/scenarios/bridge.js (SIMULARE, criptografie reală) — aceleași verificări pe implementarea Dart.
import 'package:test/test.dart';
import 'package:mesh_core/mesh_core.dart';

class St { late String m, p1, p2; }

Future<St> phaseA(Six s) async {
  final w = s.w; final st = St();
  w.setLinks([['B', 'C'], ...cl2]);
  await w.runUntil(2); st.m = await w.node('A').sendMessage(s.g1, textM);
  st.p1 = (await w.node('A').sendPosition(s.g1, 1.0001, 2.0001))!;
  await w.runUntil(4); st.p2 = (await w.node('A').sendPosition(s.g1, 1.0002, 2.0002))!;
  await w.runUntil(6); w.restart('A');
  expect(w.node('A').messages().where((x) => x['id'] == st.m).length, 1, reason: 'M persistă după restart offline');
  expect(w.node('A').store.has(st.p1), isFalse, reason: 'P1 înlocuit local');
  await w.runUntil(8); w.setLinks([...cl1, ...cl2]); await w.runUntil(30);
  return st;
}

Future<void> verifyF(Six s, St st) async {
  final f = s.w.node('F');
  expect(f.messages().where((x) => x['id'] == st.m).length, 1, reason: 'F afișează M exact o dată');
  expect(f.position(s.g1, s.hexId('A'))?['seq'], s.w.published[st.p2]!.seq, reason: 'F afișează P2');
  for (final n in ['B', 'C', 'D', 'E', 'F']) { expect(s.w.node(n).store.has(st.p1) || s.w.node(n).store.seen.containsKey(st.p1), isFalse, reason: 'P1 nu părăsește A'); }
}

Future<void> verifyBlind(Six s, St st) async {
  for (final r in ['B', 'C', 'D', 'E']) {
    final n = s.w.node(r); final e = n.store.get(st.m); if (e == null) continue;
    await expectLater(openEvent(e.env, n.myGroups(), s.w.now().floor()), throwsA(predicate((x) => x is CryptoError && x.code == 'NO_KEY')));
    expect(s.w.plaintextOnDisk(r, 'M-sintetic'), isFalse, reason: 'text în clar pe discul releului $r');
  }
}

void main() {
  for (final mode in ['cluster', 'sync', 'flood']) {
    test('punte/$mode: M o dată, doar P2, relee oarbe, răspuns și confirmare înapoi', () async {
      final s = await buildSix(mode: mode); final w = s.w; final st = await phaseA(s);
      w.setLinks([['A', 'B'], ...cl2]); await w.runUntil(40);
      w.setLinks([['A', 'B'], ...cl2, ['C', 'D']]);
      await w.runUntil(45); final r = await w.node('F').sendMessage(s.g1, 'R-sintetic de la F');
      await w.runUntil(80);
      await verifyF(s, st); await verifyBlind(s, st);
      w.setLinks([...cl1, ...cl2]); await w.runUntil(120);
      expect(w.node('A').messages().where((x) => x['id'] == r).length, 1);
      expect(w.node('A').status(st.m)['receipts'], contains(s.hexId('F')));
      expect(w.dupDisplay, 0); expect(w.posReversal, 0);
    });
  }

  test('cădere: C oprit la jumătate, B trimite doar fragmentele lipsă, C revine fără dubluri', () async {
    final s = await buildSix(); final w = s.w; final st = await phaseA(s);
    w.setLinks([['A', 'B'], ...cl2]); await w.runUntil(40);
    var fragsC = 0, fragsB = 0;
    void hook(MeshNode n) => n.hooks.onFragSent = (nd, sess, id) { if (id == st.m && sess.peer == 'D') { if (nd.name == 'C') fragsC++; if (nd.name == 'B') fragsB++; } };
    hook(w.node('C')); hook(w.node('B'));
    w.bpsOverride[w.key('C', 'D')] = 600;
    w.setLinks([['A', 'B'], ...cl2, ['C', 'D']]);
    var killed = false;
    while (!killed && w.t < 60) { await w.step(); if (fragsC >= 1 && !w.node('D').store.has(st.m)) { w.kill('C'); killed = true; } }
    final partial = w.node('D').reasm[st.m];
    expect(killed && partial != null && partial.mask != (1 << partial.cnt) - 1, isTrue, reason: 'D are M parțial');
    await w.runUntil(50); w.setLinks([...cl2, ['B', 'D']]); hook(w.node('B'));
    await w.runUntil(80);
    expect(fragsB > 0 && fragsB < partial!.cnt, isTrue, reason: 'B a trimis $fragsB/${partial!.cnt}');
    await verifyF(s, st); await verifyBlind(s, st);
    w.revive('C'); w.setLinks([...cl2, ['B', 'D'], ['C', 'D']]); await w.runUntil(110);
    expect(w.dupDisplay, 0);
    expect(w.node('F').messages().where((x) => x['id'] == st.m).length, 1);
  });

  test('fără releu: C dispare, B duce copia', () async {
    final s = await buildSix(); final w = s.w; final st = await phaseA(s);
    w.kill('C'); w.setLinks([['A', 'B'], ...cl2]); await w.runUntil(40);
    w.setLinks([...cl2, ['B', 'D']]); await w.runUntil(80);
    await verifyF(s, st); await verifyBlind(s, st);
  });

  test('contraprobă: fără punte, F nu primește M; M rămâne la A', () async {
    final s = await buildSix(); final w = s.w; final st = await phaseA(s);
    await w.runUntil(80);
    expect(w.node('F').messages().any((x) => x['id'] == st.m), isFalse);
    expect(w.node('A').store.has(st.m), isTrue);
  });

  test('simultan: transfer în ambele sensuri la aceeași punte', () async {
    final s = await buildSix(); final w = s.w; final st = await phaseA(s);
    final fm = await w.node('F').sendMessage(s.g1, 'F-sintetic simultan'); await w.node('F').sendPosition(s.g1, 3.0001, 4.0001);
    await w.runUntil(35); w.setLinks([['A', 'B'], ...cl2]); await w.runUntil(40);
    w.setLinks([['A', 'B'], ...cl2, ['C', 'D']]); await w.runUntil(70);
    await verifyF(s, st);
    w.setLinks([...cl1, ...cl2]); await w.runUntil(100);
    expect(w.node('A').messages().where((x) => x['id'] == fm).length, 1);
    expect(w.node('A').position(s.g1, s.hexId('F')), isNotNull);
  });
}
