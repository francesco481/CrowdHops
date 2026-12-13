// Port Dart al tools/protocol-lab/src/summary.js: Bloom (probabilist) + amprente exacte pe 16 bucket-uri.
import 'dart:typed_data';
import 'codec.dart';

// Reserve the full SUMMARY header and tag list before hashing, even if
// HELLO subsequently negotiates the smallest supported MTU.
const _wireBloomLimit = 64 * (Limits.minMtu - kSegOverhead) - 12 - 8 * Limits.maxTags;
const kBloomBitsPerItem = 10, kBloomK = 7;
int _u32(Uint8List b, int o) => ((b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3]) & 0xffffffff;

List<int> bloomPositions(Uint8List id, int m, int k) {
  final h1 = _u32(id, 0), h2 = _u32(id, 4) | 1;
  // aceeași aritmetică pe 32 de biți ca Math.imul + >>> 0 din JS
  return [for (var i = 0; i < k; i++) ((h1 + ((i * h2) & 0xffffffff)) & 0xffffffff) % m];
}
({Uint8List bloom, int k}) buildBloom(List<Uint8List> ids) {
  if (ids.isEmpty) return (bloom: Uint8List(0), k: kBloomK);
  var bytes = (ids.length * kBloomBitsPerItem + 7) ~/ 8; if (bytes < 8) bytes = 8; if (bytes > Limits.maxBloom) bytes = Limits.maxBloom;
  if (bytes > _wireBloomLimit) bytes = _wireBloomLimit;
  final b = Uint8List(bytes); final m = bytes * 8;
  for (final id in ids) { for (final p in bloomPositions(id, m, kBloomK)) { b[p >> 3] |= 1 << (p & 7); } }
  return (bloom: b, k: kBloomK);
}
bool bloomHas(Uint8List bloom, int k, Uint8List id) {
  if (bloom.isEmpty) return false;
  final m = bloom.length * 8;
  return bloomPositions(id, m, k).every((p) => bloom[p >> 3] & (1 << (p & 7)) != 0);
}
int bucketOf(Uint8List id) => id[0] >> 4;
List<Map<String, dynamic>> buildBuckets(List<Uint8List> ids) {
  final out = [for (var i = 0; i < Limits.buckets; i++) <String, dynamic>{'count': 0, 'fp': Uint8List(8)}];
  for (final id in ids) {
    final b = out[bucketOf(id)]; b['count'] = (b['count'] as int) + 1 > 0xffff ? 0xffff : (b['count'] as int) + 1;
    final fp = b['fp'] as Uint8List; for (var i = 0; i < 8; i++) { fp[i] ^= id[i]; }
  }
  return out;
}
int diffBuckets(List<Map> a, List<Map> b) {
  var mask = 0;
  for (var i = 0; i < Limits.buckets; i++) {
    final fa = a[i]['fp'] as Uint8List, fb = b[i]['fp'] as Uint8List; var same = a[i]['count'] == b[i]['count'];
    for (var j = 0; j < 8 && same; j++) { same = fa[j] == fb[j]; }
    if (!same) mask |= 1 << i;
  }
  return mask;
}
