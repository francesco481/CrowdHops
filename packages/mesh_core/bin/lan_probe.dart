// Oglinda Dart a tools/protocol-lab/scenarios/lan-probe.js (aceleași flag-uri, grup SINTETIC, format TCP). Ieșire 0 ⇔ OK.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:mesh_core/mesh_core.dart';

String? arg(List<String> a, String k) { final i = a.indexOf('--$k'); return i >= 0 && i + 1 < a.length ? a[i + 1] : null; }

Future<void> main(List<String> args) async {
  final role = arg(args, 'role') ?? 'A'; final count = int.parse(arg(args, 'count') ?? '10'); final timeoutS = int.parse(arg(args, 'timeout') ?? '60');
  final idA = await newIdentity(Uint8List(32)..fillRange(0, 32, 0xa1)), idF = await newIdentity(Uint8List(32)..fillRange(0, 32, 0xf1));
  final g = Group(gid: Uint8List(16)..fillRange(0, 16, 7), admin: idA.signPub, cur: 1, epochs: {1: Epoch(Uint8List(32)..fillRange(0, 32, 0x42), 0)});
  addMember(g, idA); addMember(g, idF);
  final dir = arg(args, 'dir') ?? Directory.systemTemp.createTempSync('probe-$role-').path;
  final t0 = DateTime.now().millisecondsSinceEpoch; final display = <String, int>{}; final receipts = <String>{}; final sentAt = <String, int>{};
  final hooks = Hooks()
    ..onDisplay = ((_, ev) { display[ev['id']] = (display[ev['id']] ?? 0) + 1; if (ev['type'] == 'msg') print('afișat ${ev['text']} (+${DateTime.now().millisecondsSinceEpoch - t0} ms)'); })
    ..onReceipt = ((_, msg, from) { receipts.add(msg); final s = sentAt[msg]; print('confirmare ${msg.substring(0, 8)} după ${s == null ? '?' : DateTime.now().millisecondsSinceEpoch - s} ms'); });
  final node = MeshNode(name: role, me: role == 'A' ? idA : idF, groups: [g], backend: FileBackend('$dir/log.bin'),
      nowFn: () => DateTime.now().millisecondsSinceEpoch / 1000, opts: MeshOptions(mode: 'sync', rcptBatchS: 1), hooks: hooks);
  final tr = TcpTransport(node);
  final listen = arg(args, 'listen'), connect = arg(args, 'connect');
  if (listen != null) { await tr.listen(int.parse(listen)); print('$role ascultă pe $listen'); }
  if (connect != null) { final p = connect.split(':'); await tr.connect(p[0], int.parse(p[1])); print('$role conectat'); }
  final gid = g.gidHex;
  if (role == 'A') {
    for (var i = 1; i <= count; i++) {
      Timer(Duration(milliseconds: 500 + i * 100), () async { final id = await node.sendMessage(gid, 'PROBA-$i'); sentAt[id] = DateTime.now().millisecondsSinceEpoch; });
    }
  }
  bool done() => role == 'A' ? receipts.length >= count : display.length >= count;
  while (!done() && DateTime.now().millisecondsSinceEpoch - t0 < timeoutS * 1000) { await Future.delayed(const Duration(milliseconds: 200)); }
  final dups = display.values.where((v) => v > 1).length; final ok = done() && dups == 0;
  print('$role: afișate=${display.length} dubluri=$dups confirmări=${receipts.length} ⇒ ${ok ? 'OK' : 'EȘEC'}');
  await Future.delayed(const Duration(milliseconds: 1500)); await tr.close(); exit(ok ? 0 : 1);
}
