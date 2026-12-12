// Porturi ale cazurilor esențiale din tools/protocol-lab/test/*.test.js.
import 'dart:io';
import 'dart:typed_data';
import 'package:test/test.dart';
import 'package:mesh_core/mesh_core.dart';

const T = kT0;
Uint8List seed(int b) => Uint8List(32)..fillRange(0, 32, b);
bool code(Object e, String c) => e is CryptoError && e.code == c;

void main() {
  test('codec: trunchiere și octeți în plus ⇒ CodecError; fuzz fără alte excepții', () {
    final id = Uint8List(16)..fillRange(0, 16, 0xab);
    final frames = <Frame>[
      {'t': FrType.req, 'items': [{'id': id, 'have': 5}]},
      {'t': FrType.cancel, 'reason': 2, 'ids': [id]},
      {'t': FrType.summary, 'flags': 4, 'tags': <Uint8List>[], 'held': 2, 'cutoff': T, 'k': 0, 'bloom': Uint8List(8), 'buckets': []},
    ];
    for (final f in frames) {
      final b = encodeFrame(f);
      for (var n = 0; n < b.length; n++) { expect(() => decodeFrame(b.sublist(0, n)), throwsA(isA<CodecError>())); }
      expect(() => decodeFrame(Uint8List.fromList([...b, 0])), throwsA(isA<CodecError>()));
    }
    final r = mulberry32(42);
    for (var i = 0; i < 5000; i++) {
      final b = encodeFrame(frames[i % 3]); b[(r() * b.length).floor()] = (r() * 256).floor();
      try { decodeFrame(b); } catch (e) { expect(e, isA<CodecError>()); }
    }
  });

  test('crypto: releu fără cheie, semnătură falsă, revocare + rotație', () async {
    final a = await newIdentity(seed(1)), f = await newIdentity(seed(2)), r = await newIdentity(seed(4)), x = await newIdentity(seed(3));
    final g = newGroup(a, T); addMember(g, f); addMember(g, r);
    final inv = await makeInvite(g, a);
    final gA = await acceptInvite(inv, a.signPub), gF = await acceptInvite(inv, a.signPub), gR = await acceptInvite(inv, a.signPub);
    Future<Envelope> msg(Group gg, Identity me, String t, int c) async => decodeEnvelope(await sealEvent(g: gg, me: me, type: EvType.msg, body: msgBody(t), created: c, ttlMin: 60));
    final e = await msg(gA, a, 'secret', T + 10);
    expect(String.fromCharCodes((await openEvent(e, [gF], T + 20)).body), 'secret');
    await expectLater(openEvent(e, [newGroup(x, T)], T + 20), throwsA(predicate((o) => code(o!, 'NO_KEY'))));
    await expectLater(openEvent(await msg(gA, r.withMemberId(a.memberId), 'x', T + 10), [gF], T + 20), throwsA(predicate((o) => code(o!, 'BAD_SIG'))));
    final body = await buildKeyRotation(gA, a, [r.memberId], T + 100);
    final rot = decodeEnvelope(await sealEvent(g: gA, me: a, type: EvType.keyrot, body: body, created: T + 100, ttlMin: 1440));
    await applyKeyRotation(gA, a, a.memberId, body);
    final oF = await openEvent(rot, [gF], T + 101); expect(await applyKeyRotation(gF, f, oF.senderId, oF.body), isTrue);
    final oR = await openEvent(rot, [gR], T + 101); expect(await applyKeyRotation(gR, r, oR.senderId, oR.body), isFalse);
    final after = await msg(gA, a, 'dupa', T + 200);
    expect(String.fromCharCodes((await openEvent(after, [gF], T + 201)).body), 'dupa');
    await expectLater(openEvent(after, [gR], T + 201), throwsA(predicate((o) => code(o!, 'NO_KEY'))));
    await expectLater(openEvent(await msg(gR, r, 'r', T + 300), [gF], T + 301), throwsA(predicate((o) => code(o!, 'REVOKED'))));
  });

  test('store: crash la fiecare octet al ultimei scrieri; dedup după restart', () async {
    final me = await newIdentity(seed(1)); final g = newGroup(me, T, (n) => Uint8List(n)..fillRange(0, n, 4));
    Future<Envelope> ev(int i) async => decodeEnvelope(await sealEvent(g: g, me: me, type: EvType.msg, body: msgBody('m$i'), created: T, ttlMin: 60, id: Uint8List(16)..fillRange(0, 16, i)));
    final dir = Directory.systemTemp.createTempSync('meshdart-'); final f = '${dir.path}/log.bin';
    final s = EventStore(FileBackend(f)); final a = await ev(1); s.put(a, now: T);
    final okLen = File(f).lengthSync(); s.put(await ev(2), now: T); s.be.close();
    final full = File(f).readAsBytesSync();
    for (var cut = okLen; cut < full.length; cut++) {
      File(f).writeAsBytesSync(full.sublist(0, cut));
      final be = FileBackend(f); final r = EventStore(be);
      expect(r.has(hex(a.id)), isTrue); expect(r.has(hex(Uint8List(16)..fillRange(0, 16, 2))), isFalse);
      expect(File(f).lengthSync(), okLen); expect(r.put(a, now: T), 'dup'); be.close();
    }
  });

  test('nod: o singură afișare după restarturi; confirmare persistentă peste restart', () async {
    final w = World(seed: 3, mode: 'cluster');
    final a = await newIdentity(seed(1)), f = await newIdentity(seed(2));
    final g = newGroup(a, T); addMember(g, f); final inv = await makeInvite(g, a);
    w.addNode('A', me: a, groups: [await acceptInvite(inv)], cluster: 1); w.addNode('F', me: f, groups: [await acceptInvite(inv)], cluster: 1);
    final id = await w.node('A').sendMessage(g.gidHex, 'm1');
    w.link('A', 'F'); await w.runUntil(5);
    w.unlink('A', 'F'); w.restart('F'); w.link('A', 'F'); await w.runUntil(10);
    w.restart('A'); w.link('A', 'F'); await w.runUntil(15);
    expect(w.node('F').messages().where((m) => m['id'] == id).length, 1);
    expect(w.dupDisplay, 0);
    expect(w.node('A').status(id)['receipts'], [hex(f.memberId)]);
  });

  test('cameră deschisă: expeditor necunoscut acceptat cu semnătura proprie; falsificarea respinsă', () async {
    final a = await newIdentity(seed(1)), x = await newIdentity(seed(9)), r = await newIdentity(seed(5));
    Group pub() => Group(gid: Uint8List(16), admin: Uint8List(32), cur: 1, epochs: {1: Epoch(Uint8List(32)..fillRange(0, 32, 0x50), 0)}, open: true);
    final raw = await sealEvent(g: pub(), me: x, type: EvType.msg, body: msgBody('salut public'), created: T, ttlMin: 60);
    final o = await openEvent(decodeEnvelope(raw), [pub()], T + 1);
    expect(String.fromCharCodes(o.body), 'salut public'); expect(hex(o.senderId), hex(x.memberId));
    await expectLater(openEvent(decodeEnvelope(await sealEvent(g: pub(), me: r.withMemberId(a.memberId), type: EvType.msg, body: msgBody('fals'), created: T, ttlMin: 60)), [pub()], T + 1),
        throwsA(predicate((e) => e is CryptoError)));
  });
}
