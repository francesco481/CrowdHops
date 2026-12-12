// Compatibilitate cu implementarea de referință (Node): vectori sintetici din tools/protocol-lab/vectors/v1.txt.
import 'dart:io';
import 'dart:typed_data';
import 'package:test/test.dart';
import 'package:mesh_core/mesh_core.dart';

void main() {
  final v = <String, String>{};
  for (final l in File('../../tools/protocol-lab/vectors/v1.txt').readAsLinesSync()) {
    final i = l.indexOf('='); if (l.startsWith('#') || i < 0) continue; v[l.substring(0, i)] = l.substring(i + 1);
  }
  Uint8List h(String k) => unhex(v[k]!);
  int n(String k) => int.parse(v[k]!);
  final epochKey = h('epoch_key');

  Future<Identity> sender() => identityFromSecret(cat([h('sender_sign_seed'), Uint8List(32)]));
  Group group(Identity a) => Group(gid: h('gid'), admin: a.signPub, cur: 1, epochs: {1: Epoch(epochKey, n('created'))})..members[hex(a.memberId)] = Member(a.signPub, a.dhPub);

  test('member_id, tag, slot', () async {
    final a = await sender();
    expect(hex(a.signPub), v['sender_sign_pub']);
    expect(hex(a.memberId), v['sender_member_id']);
    expect(hex(groupTag(epochKey, n('day'))), v['msg_gtag']);
    expect(hex(slotOf(epochKey, a.memberId, dayOf(n('pos_created')))), v['pos_slot']);
  });

  test('deschide plicurile MSG și POS sigilate de Node', () async {
    final a = await sender(); final g = group(a);
    final m = await openEvent(decodeEnvelope(h('msg_envelope')), [g], n('created') + 1);
    expect(hex(m.body), v['msg_text_utf8']);
    final p = await openEvent(decodeEnvelope(h('pos_envelope')), [g], n('pos_created') + 1);
    expect(hex(p.body), v['pos_body']); expect(p.env.seq, n('pos_seq')); expect(hex(p.env.slot!), v['pos_slot']);
  });

  test('octet modificat ⇒ respins', () async {
    final a = await sender(); final g = group(a);
    for (final i in [20, h('msg_envelope').length - 1]) {
      final b = h('msg_envelope'); b[i] ^= 1;
      await expectLater(openEvent(decodeEnvelope(b), [g], n('created') + 1), throwsA(isA<Exception>()));
    }
  });

  test('reasamblare DATA și re-codare HELLO/SUMMARY identică', () {
    final frames = v['data_frames']!.split(',').map(unhex).map(decodeFrame).toList();
    final env = cat([for (final f in frames..sort((x, y) => (x['idx'] as int) - (y['idx'] as int))) f['chunk'] as Uint8List]);
    expect(hex(env), v['msg_envelope']);
    for (final k in ['hello_frame', 'summary_frame']) { expect(hex(encodeFrame(decodeFrame(h(k)))), v[k]); }
  });

  test('sigilare Dart identică octet cu octet cu Node (Ed25519 determinist)', () async {
    final a = await sender(); final g = group(a);
    final raw = await sealEvent(g: g, me: a, type: EvType.msg, body: h('seal_text_utf8'), created: n('seal_created'), ttlMin: n('seal_ttl_min'), id: h('seal_id'));
    expect(hex(raw), v['sealed_expected']);
  });
}
