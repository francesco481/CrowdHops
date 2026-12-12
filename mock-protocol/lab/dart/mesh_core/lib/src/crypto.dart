// Port Dart al ../../src/crypto.js. Primitive: Ed25519, X25519, HKDF-SHA256, HMAC-SHA256, AES-256-GCM (package:cryptography).
// HMAC/HKDF/SHA-256/AES-GCM sunt folosite sincron (implementările Dart ale bibliotecii); Ed25519/X25519 sunt asincrone.
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart';
import 'codec.dart';

Uint8List L(String s) => Uint8List.fromList(utf8.encode(s));
Uint8List cat(List<List<int>> parts) { final b = BytesBuilder(copy: false); for (final p in parts) b.add(p); return b.toBytes(); }
Uint8List u32be(int v) => Uint8List.fromList([(v >> 24) & 0xff, (v >> 16) & 0xff, (v >> 8) & 0xff, v & 0xff]);
String hex(List<int> b) => b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
Uint8List unhex(String s) => Uint8List.fromList([for (var i = 0; i < s.length; i += 2) int.parse(s.substring(i, i + 2), radix: 16)]);
bool beq(List<int> a, List<int> b) { if (a.length != b.length) return false; var d = 0; for (var i = 0; i < a.length; i++) { d |= a[i] ^ b[i]; } return d == 0; }
final _rnd = Random.secure();
Uint8List randomBytes(int n) => Uint8List.fromList([for (var i = 0; i < n; i++) _rnd.nextInt(256)]);

const kDay = 86400;
const kRotationGraceS = 300;
int dayOf(int unixS) => unixS ~/ kDay;

class CryptoError implements Exception {
  final String code; final String? msg;
  CryptoError(this.code, [this.msg]);
  @override
  String toString() => 'CryptoError($code${msg != null ? ': $msg' : ''})';
}

const _sha = DartSha256();
final _hmac = DartHmac(_sha);
Uint8List sha256(List<List<int>> parts) => Uint8List.fromList(_sha.hashSync(cat(parts)).bytes);
Uint8List hmac(List<int> key, List<List<int>> parts) =>
    Uint8List.fromList(_hmac.calculateMacSync(cat(parts), secretKeyData: SecretKeyData(key), nonce: const []).bytes);
// HKDF-SHA256 (RFC 5869)
Uint8List hkdf(List<int> ikm, List<int> salt, List<int> info, [int len = 32]) {
  final prk = hmac(salt.isEmpty ? Uint8List(32) : salt, [ikm]);
  final out = BytesBuilder(); var t = Uint8List(0); var i = 1;
  while (out.length < len) { t = hmac(prk, [t, info, [i++]]); out.add(t); }
  return Uint8List.fromList(out.toBytes().sublist(0, len));
}

final _gcm = DartAesGcm.with256bits(nonceLength: 12);
final _zeroNonce = Uint8List(12);
Uint8List gcmSeal(List<int> key, List<int> aad, List<int> pt) {
  final box = _gcm.encryptSync(pt, secretKeyData: SecretKeyData(key), nonce: _zeroNonce, aad: aad);
  return cat([box.cipherText, box.mac.bytes]);
}
Uint8List gcmOpen(List<int> key, List<int> aad, Uint8List ct) {
  if (ct.length < 16) throw CryptoError('BAD_AUTH', 'ct scurt');
  try {
    return Uint8List.fromList(_gcm.decryptSync(SecretBox(ct.sublist(0, ct.length - 16), nonce: _zeroNonce, mac: Mac(ct.sublist(ct.length - 16))),
        secretKeyData: SecretKeyData(key), aad: aad));
  } catch (_) { throw CryptoError('BAD_AUTH', 'GCM'); }
}

final _ed = Ed25519();
final _x = X25519();

class Identity {
  final Uint8List signSeed, dhSeed, signPub, dhPub, memberId;
  final SimpleKeyPair signKp, dhKp;
  Identity._(this.signSeed, this.dhSeed, this.signKp, this.dhKp, this.signPub, this.dhPub) : memberId = memberIdOf(signPub);
  Identity withMemberId(Uint8List mid) => _Forged(this, mid);
}
class _Forged extends Identity {
  final Uint8List _mid;
  _Forged(Identity i, this._mid) : super._(i.signSeed, i.dhSeed, i.signKp, i.dhKp, i.signPub, i.dhPub);
  @override
  Uint8List get memberId => _mid;
}
Uint8List memberIdOf(List<int> signPub) => Uint8List.fromList(sha256([L('CHv1 member'), signPub]).sublist(0, 8));

// newIdentity(seed): derivare deterministă identică cu JS (doar pentru vectori/probe sintetice); fără seed ⇒ aleator.
Future<Identity> newIdentity([List<int>? seed]) async {
  final sSeed = seed != null ? hkdf(seed, L('id'), L('ed25519')) : randomBytes(32);
  final dSeed = seed != null ? hkdf(seed, L('id'), L('x25519')) : randomBytes(32);
  return identityFromSecret(cat([sSeed, dSeed]));
}
Future<Identity> identityFromSecret(Uint8List secret64) async {
  final sSeed = Uint8List.fromList(secret64.sublist(0, 32)), dSeed = Uint8List.fromList(secret64.sublist(32, 64));
  final sKp = await _ed.newKeyPairFromSeed(sSeed), dKp = await _x.newKeyPairFromSeed(dSeed);
  final sPub = Uint8List.fromList((await sKp.extractPublicKey()).bytes), dPub = Uint8List.fromList((await dKp.extractPublicKey()).bytes);
  return Identity._(sSeed, dSeed, sKp, dKp, sPub, dPub);
}
Uint8List exportIdentitySecret(Identity id) => cat([id.signSeed, id.dhSeed]);

Future<Uint8List> sign(Identity id, List<int> msg) async => Uint8List.fromList((await _ed.sign(msg, keyPair: id.signKp)).bytes);
Future<bool> verify(List<int> signPub, List<int> msg, List<int> sig) async {
  try { return await _ed.verify(msg, signature: Signature(sig, publicKey: SimplePublicKey(signPub, type: KeyPairType.ed25519))); } catch (_) { return false; }
}

Uint8List groupTag(List<int> epochKey, int day) => hmac(epochKey, [L('CHv1 tag'), u32be(day)]).sublist(0, 8);
Uint8List slotOf(List<int> epochKey, List<int> memberId, int day, [int type = EvType.pos]) =>
    hmac(epochKey, [L('CHv1 slot'), memberId, u32be(day), if (type != EvType.pos) [type]]).sublist(0, 8);
Uint8List _eventKey(List<int> epochKey, List<int> id) => hkdf(epochKey, id, L('CHv1 evt'));
Uint8List _sigInput(List<int> header, List<int> senderId, List<int> body) => cat([L('CHv1 sig'), header, senderId, body]);

class Epoch { final Uint8List key; final int start; Epoch(this.key, this.start); }
class Member { final Uint8List signPub, dhPub; int? revokedAt; Member(this.signPub, this.dhPub, [this.revokedAt]); }
class Group {
  Uint8List gid, admin; int cur; final Map<int, Epoch> epochs; final Map<String, Member> members; bool selfRevoked;
  /// Cameră deschisă (ca „Public” din demo): orice deținător al cheii poate scrie; cheia publică a expeditorului
  /// călătorește în textul cifrat și semnătura e verificată cu ea. Nu oferă confidențialitate față de cine are aplicația.
  bool open;
  Group({required this.gid, required this.admin, required this.cur, Map<int, Epoch>? epochs, Map<String, Member>? members, this.selfRevoked = false, this.open = false})
      : epochs = epochs ?? {}, members = members ?? {};
  Uint8List get curKey => epochs[cur]!.key;
  String get gidHex => hex(gid);
}

Group newGroup(Identity admin, int now, [Uint8List Function(int)? rnd]) {
  final r = rnd ?? randomBytes;
  final g = Group(gid: r(16), admin: admin.signPub, cur: 1);
  g.epochs[1] = Epoch(r(32), now);
  addMember(g, admin);
  return g;
}
void addMember(Group g, Identity id) => g.members[hex(id.memberId)] = Member(Uint8List.fromList(id.signPub), Uint8List.fromList(id.dhPub));

Future<Uint8List> makeInvite(Group g, Identity admin) async {
  final parts = <List<int>>[g.gid, u32be(g.cur), g.curKey, u32be(g.epochs[g.cur]!.start), g.admin, [g.members.length]];
  g.members.forEach((h, m) => parts.addAll([unhex(h), m.signPub, m.dhPub]));
  final body = cat(parts);
  return cat([body, await sign(admin, cat([L('CHv1 invite'), body]))]);
}
Future<Group> acceptInvite(Uint8List blob, [List<int>? expectedAdminPub]) async {
  final body = blob.sublist(0, blob.length - 64), sig = blob.sublist(blob.length - 64);
  final admin = body.sublist(56, 88);
  if (expectedAdminPub != null && !beq(admin, expectedAdminPub)) throw CryptoError('BAD_INVITE', 'admin neașteptat');
  if (!await verify(admin, cat([L('CHv1 invite'), body]), sig)) throw CryptoError('BAD_INVITE', 'semnătură');
  final bd = ByteData.sublistView(body);
  final g = Group(gid: body.sublist(0, 16), admin: admin, cur: bd.getUint32(16));
  g.epochs[g.cur] = Epoch(body.sublist(20, 52), bd.getUint32(52));
  final n = body[88]; var o = 89;
  for (var i = 0; i < n; i++) { g.members[hex(body.sublist(o, o + 8))] = Member(body.sublist(o + 8, o + 40), body.sublist(o + 40, o + 72)); o += 72; }
  return g;
}

Future<Uint8List> sealEvent({required Group g, required Identity me, required int type, required Uint8List body, required int created,
    required int ttlMin, int seq = 0, Uint8List? id, int? epoch}) async {
  final eid = id ?? randomBytes(16);
  final key = g.epochs[epoch ?? g.cur]!.key; final day = dayOf(created);
  if (g.open) body = cat([me.signPub, body]);
  final replaceable = type == EvType.pos || type == EvType.presence;
  final ctLen = 8 + 64 + body.length + 16;
  if (ctLen > Limits.maxCt) throw CryptoError('TOO_BIG', '$ctLen');
  final header = encodeEnvelopeHeader(type: type, flags: replaceable ? kReplaceable : 0, id: eid, gtag: groupTag(key, day), created: created,
      ttlMin: ttlMin, slot: replaceable ? slotOf(key, me.memberId, day, type) : null, seq: seq, ctLen: ctLen);
  final sig = await sign(me, _sigInput(header, me.memberId, body));
  return cat([header, gcmSeal(_eventKey(key, eid), header, cat([me.memberId, sig, body]))]);
}

class Opened { final Group g; final int epoch; final bool staleEpoch; final Uint8List senderId, body; final Envelope env;
  Opened(this.g, this.epoch, this.staleEpoch, this.senderId, this.body, this.env); }

Future<Opened> openEvent(Envelope env, List<Group> groups, int now) async {
  if (env.expiresAt < now) throw CryptoError('EXPIRED');
  final day = dayOf(env.created);
  for (final g in groups) {
    for (final e in g.epochs.entries) {
      if (!beq(groupTag(e.value.key, day), env.gtag)) continue;
      final pt = gcmOpen(_eventKey(e.value.key, env.id), env.header, env.ct);
      if (pt.length < 72) throw CryptoError('BAD_FORMAT');
      final senderId = pt.sublist(0, 8), sig = pt.sublist(8, 72); var body = pt.sublist(72);
      var m = g.members[hex(senderId)];
      if (g.open) {
        if (body.length < 32 || !beq(memberIdOf(body.sublist(0, 32)), senderId)) throw CryptoError('BAD_FORMAT');
        m ??= Member(body.sublist(0, 32), Uint8List(32));
      }
      if (m == null) throw CryptoError('UNKNOWN_SENDER');
      if (!await verify(m.signPub, _sigInput(env.header, senderId, body), sig)) throw CryptoError('BAD_SIG');
      if (g.open) body = body.sublist(32);
      if (env.slot != null && !beq(slotOf(e.value.key, senderId, day, env.type), env.slot!)) throw CryptoError('BAD_SLOT');
      if (m.revokedAt != null && env.created >= m.revokedAt!) throw CryptoError('REVOKED', 'expeditor revocat');
      final next = g.epochs[e.key + 1];
      return Opened(g, e.key, next != null && env.created >= next.start + kRotationGraceS, senderId, body, env);
    }
  }
  throw CryptoError('NO_KEY');
}

// ---------- rotație ----------
Future<Uint8List> buildKeyRotation(Group g, Identity admin, List<Uint8List> revoke, int now, [Uint8List Function(int)? rnd]) async {
  final r = rnd ?? randomBytes;
  final newEpoch = g.cur + 1, newKey = r(32);
  final revoked = revoke.map(hex).toList();
  final parts = <List<int>>[u32be(newEpoch), u32be(now), [revoked.length]];
  for (final h in revoked) { parts.addAll([unhex(h), u32be(now)]); }
  final keep = g.members.entries.where((e) => !revoked.contains(e.key) && e.value.revokedAt == null).toList();
  parts.add([keep.length]);
  for (final e in keep) {
    final eph = await _x.newKeyPairFromSeed(randomBytes(32));
    final ephPub = Uint8List.fromList((await eph.extractPublicKey()).bytes);
    final shared = await (await _x.sharedSecretKey(keyPair: eph, remotePublicKey: SimplePublicKey(e.value.dhPub, type: KeyPairType.x25519))).extractBytes();
    final kek = hkdf(shared, cat([ephPub, e.value.dhPub]), cat([L('CHv1 wrap'), g.gid, u32be(newEpoch)]));
    parts.addAll([unhex(e.key), ephPub, gcmSeal(kek, cat([g.gid, u32be(newEpoch), unhex(e.key)]), newKey)]);
  }
  return cat(parts);
}
Future<bool> applyKeyRotation(Group g, Identity me, Uint8List senderId, Uint8List b) async {
  if (!beq(g.members[hex(senderId)]?.signPub ?? const [], g.admin)) throw CryptoError('NOT_ADMIN');
  final bd = ByteData.sublistView(b);
  final newEpoch = bd.getUint32(0), start = bd.getUint32(4);
  if (newEpoch <= g.cur) return false;
  var o = 8; final nr = b[o++];
  for (var i = 0; i < nr; i++) { final m = g.members[hex(b.sublist(o, o + 8))]; if (m != null) m.revokedAt = bd.getUint32(o + 8); o += 12; }
  final nw = b[o++]; Uint8List? got;
  for (var i = 0; i < nw; i++) {
    final mid = b.sublist(o, o + 8), ephPub = b.sublist(o + 8, o + 40), wrapped = b.sublist(o + 40, o + 88); o += 88;
    if (!beq(mid, me.memberId)) continue;
    final shared = await (await _x.sharedSecretKey(keyPair: me.dhKp, remotePublicKey: SimplePublicKey(ephPub, type: KeyPairType.x25519))).extractBytes();
    final kek = hkdf(shared, cat([ephPub, me.dhPub]), cat([L('CHv1 wrap'), g.gid, u32be(newEpoch)]));
    got = gcmOpen(kek, cat([g.gid, u32be(newEpoch), mid]), wrapped);
  }
  if (got == null) { g.selfRevoked = true; return false; }
  g.epochs[newEpoch] = Epoch(got, start); g.cur = newEpoch;
  return true;
}

// ---------- roster (tip 7) ----------
Uint8List rosterBody(Group g) => cat([[g.members.length], for (final e in g.members.entries) ...[unhex(e.key), e.value.signPub, e.value.dhPub]]);
int applyRoster(Group g, Uint8List senderId, Uint8List b) {
  if (!beq(g.members[hex(senderId)]?.signPub ?? const [], g.admin)) throw CryptoError('NOT_ADMIN');
  var added = 0;
  for (var i = 0, o = 1; i < b[0]; i++, o += 72) {
    final mid = b.sublist(o, o + 8), sp = b.sublist(o + 8, o + 40), dp = b.sublist(o + 40, o + 72);
    if (!beq(memberIdOf(sp), mid) || g.members.containsKey(hex(mid))) continue;
    g.members[hex(mid)] = Member(sp, dp); added++;
  }
  return added;
}

// Secret local (cheile de grup din fișierul aplicației), cifrat cu o cheie de dispozitiv ținută în Keychain/Keystore.
final _gcmRnd = DartAesGcm.with256bits(nonceLength: 12);
Uint8List sealLocal(List<int> key, List<int> pt) { final n = randomBytes(12); final b = _gcmRnd.encryptSync(pt, secretKeyData: SecretKeyData(key), nonce: n); return cat([n, b.cipherText, b.mac.bytes]); }
Uint8List openLocal(List<int> key, Uint8List c) => Uint8List.fromList(_gcmRnd.decryptSync(SecretBox(c.sublist(12, c.length - 16), nonce: c.sublist(0, 12), mac: Mac(c.sublist(c.length - 16))), secretKeyData: SecretKeyData(key)));

// ---------- corpuri ----------
const kMaxTextChars = 280, kMaxTextBytes = 1024;
Uint8List msgBody(String text) {
  if (text.runes.length > kMaxTextChars) throw CryptoError('TOO_LONG', 'peste 280 caractere');
  final b = L(text); if (b.length > kMaxTextBytes) throw CryptoError('TOO_LONG', 'peste 1024 B');
  return b;
}
Uint8List posBody(double lat, double lon, int acc) {
  final b = ByteData(10)..setInt32(0, (lat * 1e7).round())..setInt32(4, (lon * 1e7).round())..setUint16(8, acc);
  return b.buffer.asUint8List();
}
({double lat, double lon, int acc}) parsePos(Uint8List b) { final d = ByteData.sublistView(b); return (lat: d.getInt32(0) / 1e7, lon: d.getInt32(4) / 1e7, acc: d.getUint16(8)); }
Uint8List idsBody(List<Uint8List> ids) => cat([[ids.length], ...ids]);
List<Uint8List> parseIds(Uint8List b) => [for (var i = 0; i < b[0]; i++) b.sublist(1 + i * 16, 17 + i * 16)];
