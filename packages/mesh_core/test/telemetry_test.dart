import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:test/test.dart';
import 'package:mesh_core/mesh_core.dart';

void main() {
  test('jurnal §9: câmpuri obligatorii în ordine, seq crescător, mono_us monoton, listă albă', () async {
    final d = Directory.systemTemp.createTempSync('tel-');
    final t = TelemetryLog(d, session: 'demo01', node: 'A', boot: 'run01');
    t.log('start', {'app_version': '0.2.0', 'protocol_version': 1, 'mode': 'ble'});
    t.log('tx', {'peer': 'B', 'msg': 'm01', 'bytes': 240, 'text': 'NU', 'key': 'NU'});
    t.log('necunoscut');
    final f = await t.export('${d.path}/out.jsonl');
    final lines = f.readAsLinesSync(); expect(lines.length, 2);
    final o = jsonDecode(lines[1]) as Map;
    expect(o.keys.take(7).toList(), ['v', 'session', 'node', 'boot', 'seq', 'mono_us', 'event']);
    expect(o['seq'], 2); expect(o.containsKey('text'), isFalse); expect(o.containsKey('key'), isFalse); expect(o['transport'], 'ble');
    expect((jsonDecode(lines[0]) as Map)['mono_us'] as int, lessThanOrEqualTo(o['mono_us'] as int));
  });
  test('linie parțială după crash ignorată; retenție cu contor de pierderi', () async {
    final d = Directory.systemTemp.createTempSync('tel-');
    final t = TelemetryLog(d, session: 's', node: 'A', maxBytes: 3000, segmentBytes: 1000);
    for (var i = 0; i < 100; i++) { t.log('sample', {'queue': i}); }
    await t.flush();
    t.segments().last.writeAsStringSync('{"v":1,"sess', mode: FileMode.append);
    final lines = (await t.export('${d.path}/o.jsonl')).readAsLinesSync();
    expect(t.lost, greaterThan(0)); expect(lines.length + t.lost, 100);
  });
  test('nodul emite evenimente §9 printr-o legătură simulată', () async {
    final w = World(seed: 2);
    final a = await newIdentity(Uint8List(32)..fillRange(0, 32, 1)), f = await newIdentity(Uint8List(32)..fillRange(0, 32, 2));
    final g = newGroup(a, kT0); addMember(g, f); final inv = await makeInvite(g, a);
    w.addNode('A', me: a, groups: [await acceptInvite(inv)], cluster: 1); w.addNode('F', me: f, groups: [await acceptInvite(inv)], cluster: 1);
    final ev = <String>[]; w.node('F').hooks.onTrace = (e, _) => ev.add(e); w.node('A').hooks.onTrace = (e, _) => ev.add(e);
    await w.node('A').sendMessage(g.gidHex, 'x'); w.link('A', 'F'); await w.runUntil(15);
    for (final e in ['create', 'link_up', 'tx', 'rx', 'store', 'display', 'ack', 'discover']) { expect(ev, contains(e)); }
  });
  test('cheile de grup se scriu cifrate când există cheie de dispozitiv', () async {
    final key = randomBytes(32); final be = MemBackend();
    final a = await newIdentity();
    final n = MeshNode(name: 'A', me: a, backend: be, nowFn: () => kT0.toDouble(), localKey: key); final g = n.createGroup();
    expect(String.fromCharCodes(be.bytes()).contains(hex(g.curKey)), isFalse);
    final n2 = MeshNode(name: 'A', me: a, backend: be..reopen(), nowFn: () => kT0.toDouble(), localKey: key);
    expect(hex(n2.groups[g.gidHex]!.curKey), hex(g.curKey));
  });
  test('ROSTER: membru adăugat offline acceptat după rosterul adminului', () async {
    final w = World(seed: 5);
    final a = await newIdentity(Uint8List(32)..fillRange(0, 32, 1)), f = await newIdentity(Uint8List(32)..fillRange(0, 32, 2)), b = await newIdentity(Uint8List(32)..fillRange(0, 32, 3));
    final g = newGroup(a, kT0); addMember(g, f); final inv = await makeInvite(g, a);
    w.addNode('A', me: a, groups: [await acceptInvite(inv)], cluster: 1); w.addNode('F', me: f, groups: [await acceptInvite(inv)], cluster: 1);
    await w.node('A').addMemberAndAnnounce(g.gidHex, b.signPub, b.dhPub);
    final invB = await makeInvite(w.node('A').groups[g.gidHex]!, a);
    w.addNode('B', me: b, groups: [await acceptInvite(invB, a.signPub)], cluster: 1);
    final id = await w.node('B').sendMessage(g.gidHex, 'de la B');
    w.link('B', 'F'); await w.runUntil(5);
    expect(w.node('F').messages(), isEmpty);
    w.link('A', 'F'); await w.runUntil(80);
    expect(w.node('F').messages().where((m) => m['id'] == id).length, 1);
  });

  test('PREZENȚĂ: legătura directă e legată de identitate; prezența veche nu o înlocuiește pe cea nouă', () async {
    final w = World(seed: 7);
    final a = await newIdentity(Uint8List(32)..fillRange(0, 32, 1)), f = await newIdentity(Uint8List(32)..fillRange(0, 32, 2));
    final g = newGroup(a, kT0); addMember(g, f); final inv = await makeInvite(g, a);
    w.addNode('A', me: a, groups: [await acceptInvite(inv)], cluster: 1); w.addNode('F', me: f, groups: [await acceptInvite(inv)], cluster: 1);
    final seen = <String>[]; w.node('F').hooks.onDisplay = (n, ev) { if (ev['type'] == 'presence') seen.add('${ev['name']}/${ev['direct']}'); };
    await w.node('A').sendPresence(g.gidHex, 'Ana'); await w.runUntil(2); await w.node('A').sendPresence(g.gidHex, 'Ana2');
    w.link('A', 'F'); await w.runUntil(10);
    expect(w.node('F').sessions['A']!.memberHex, hex(a.memberId));
    expect(seen, ['Ana2/true']);                        // doar ultima prezență (slot înlocuibil), primită direct
    expect(w.node('A').store.events.values.where((e) => e.env.type == EvType.presence).length, 1);
  });
}
