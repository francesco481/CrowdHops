import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mesh_core/mesh_core.dart' as core;

void main() {
  for (final mtu in [64, 180]) {
    test('control queue progresses across BLE batches at MTU $mtu', () async {
      final six = await core.buildSix(mode: 'sync');
      final a = six.w.node('A');
      final b = six.w.node('B');
      final session = a.linkUp('B', mtu: mtu);
      b.linkUp('A', mtu: mtu);
      for (var i = 0; i < 255; i++) {
        session.acks.add(Uint8List(16)..[0] = i);
      }
      final budget = mtu * 8;
      expect(a.pull('B', 0), isEmpty);
      var bytes = 0;
      for (var round = 0; round < 16; round++) {
        final frames = a.pull('B', budget);
        final sent = frames.fold<int>(0, (n, frame) => n + frame.length);
        expect(sent, lessThanOrEqualTo(budget));
        bytes += sent;
        for (final frame in frames) {
          expect(frame.length, lessThanOrEqualTo(mtu));
          await b.receive('A', frame);
        }
      }
      expect(b.custody, hasLength(255));
      expect(session.ctrl, isEmpty);
      expect(a.stats['txBytes'], bytes);
    });
  }

  test('a HELLO with a new temporary id restarts the session on a link that stayed up', () async {
    final six = await core.buildSix(mode: 'sync');
    final a = six.w.node('A');
    final f = six.w.node('F');
    Future<void> exchange() async {
      for (var round = 0; round < 6; round++) {
        for (final frame in a.pull('F', 8192)) {
          await f.receive('A', frame);
        }
        for (final frame in f.pull('A', 8192)) {
          await a.receive('F', frame);
        }
      }
    }

    a.linkUp('F');
    f.linkUp('A');
    await exchange();
    final oldSession = f.sessions['A']!;
    expect(oldSession.gotSummary, isTrue);

    // A's app starts again; the radio link, and so F's session, stayed.
    a.linkDown('F');
    a.eph = Uint8List.fromList(List.filled(8, 0x5a));
    a.linkUp('F');
    await exchange();

    expect(identical(f.sessions['A'], oldSession), isFalse, reason: 'F started over');
    expect(f.sessions['A']!.hello!['eph'], a.eph);
    expect(a.sessions['F']!.hello, isNotNull, reason: 'A was greeted again at once');
    expect(a.sessions['F']!.gotSummary, isTrue, reason: 'and got F\'s inventory');
    expect(f.sessions['A']!.gotSummary, isTrue);
  });

  test('blocked link keeps only the newest HELLO before SUMMARY', () async {
    final six = await core.buildSix(mode: 'sync');
    final a = six.w.node('A');
    a.linkUp('B');
    for (var i = 1; i <= 20; i++) {
      six.w.t = i * 15.0;
      a.env['battery'] = 90 - i;
      await a.tick();
    }
    final frames = a.pull('B', 8192).map(core.decodeFrame).toList();
    final hellos = frames.where((f) => f['t'] == core.FrType.hello);
    expect(hellos, hasLength(1));
    expect(hellos.single['battery'], 70);
    expect(frames[1]['t'], core.FrType.summary);
  });

  test('blocked inventory only announces current app state and message', () async {
    final six = await core.buildSix(mode: 'sync');
    final w = six.w;
    w.link('A', 'F');
    await w.runUntil(2);
    final a = w.node('A');
    late String last;
    for (var i = 0; i < 100; i++) {
      w.t++;
      last = await a.sendAppState(six.g1, Uint8List.fromList([i]));
      expect(a.pull('F', i % 2), isEmpty);
    }
    final msg = await a.sendApp(six.g1, Uint8List(1));
    final frames = a.pull('F', 8 * 180).map(core.decodeFrame);
    final ids = [
      for (final f in frames)
        if (f['t'] == core.FrType.inv)
          for (final it in f['items']) core.hex(it['id']),
    ];
    expect(ids, [last, msg]);
  });

  for (final bilateral in [false, true]) {
    test('recover lost SUMMARY without reconnect, bilateral=$bilateral', () async {
      final six = await core.buildSix(mode: 'sync');
      final w = six.w;
      final a = w.node('A');
      final f = w.node('F');
      w.link('A', 'F');
      for (final (src, dst) in [(a, f), (f, a)]) {
        for (final b in src.pull(dst.name, 8192)) {
          if (b[1] != core.FrType.summary || (!bilateral && src == a)) {
            await dst.receive(src.name, b);
          }
        }
      }
      final id = await a.sendSos(six.g1);
      w.t = 2;
      await a.tick();
      for (final b in a.pull('F', 8192)) {
        await f.receive('A', b);
      }
      f.pull('A', 8192); // Drop the first recovery response, too.
      await w.runUntil(12);
      expect(f.activeSos(), contains(id));
      expect(w.dupDisplay, 0);
      expect(a.sessions['F']!.gotSummary, isTrue);
      expect(f.sessions['A']!.gotSummary, isTrue);
    });
  }

  test('large Bloom fits 64 segments at minimum MTU with every tag', () {
    final ids = List.generate(8000, (i) {
      final id = Uint8List(16);
      ByteData.sublistView(id).setUint32(0, i);
      return id;
    });
    final bl = core.buildBloom(ids);
    final frame = core.encodeFrame({
      't': core.FrType.summary,
      'flags': 2,
      'tags': List.generate(core.Limits.maxTags, (_) => Uint8List(8)),
      'held': ids.length,
      'k': bl.k,
      'bloom': bl.bloom,
      'buckets': [],
    });
    expect(frame.length, lessThanOrEqualTo(64 * (core.Limits.minMtu - core.kSegOverhead)));
    expect(ids.every((id) => core.bloomHas(bl.bloom, bl.k, id)), isTrue);
  });

  test('queued data expires during suspension, even before next tick', () async {
    final six = await core.buildSix(mode: 'sync');
    final w = six.w;
    final a = w.node('A');
    final f = w.node('F');
    w.link('A', 'F');
    await w.runUntil(2);
    final id = await a.sendSos(six.g1);
    for (final b in a.pull('F', 1440)) {
      await f.receive('A', b);
    }
    for (final b in f.pull('A', 1440)) {
      await a.receive('F', b);
    }
    expect(a.sessions['F']!.queued, contains(id));
    w.t += 7201;
    expect(a.pull('F', 1440).any((b) => b[1] == core.FrType.data), isFalse);
    await a.tick();
    expect(a.store.get(id), isNull);
  });

  test('a live link repairs missing app data after 150 seconds of loss', () async {
    final six = await core.buildSix(mode: 'sync');
    final w = six.w;
    final a = w.node('A');
    final f = w.node('F');
    w.link('A', 'F');
    await w.runUntil(2);
    final id = await a.sendApp(six.g1, Uint8List(32));
    for (var i = 0; i < 150; i++) {
      w.t++;
      await a.tick();
      await f.tick();
      a.pull('F', 1440);
      f.pull('A', 1440);
    }
    expect(f.store.known(id), isFalse);
    await w.runUntil(185);
    expect(f.store.known(id), isTrue);
    expect(w.dupDisplay, 0);
  });
}
