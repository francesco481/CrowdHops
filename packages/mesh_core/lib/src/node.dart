// Port Dart al tools/protocol-lab/src/node.js (motorul protocolului, independent de transport).
// Diferență față de JS: criptografia Ed25519 e asincronă, deci receive/tick/send* întorc Future. Toate operațiile care
// modifică starea trec printr-un lanț serial per nod, astfel încât socket-uri, timere și UI să nu se întrepătrundă.
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'codec.dart';
import 'crypto.dart';
import 'store.dart';
import 'summary.dart';
import 'cluster.dart';

const _sfAll = 1, _sfBloom = 2, _sfCheck = 4;
const _classes = [5, 4, 3, 2, 1];
const _weight = {5: 8, 4: 4, 3: 4, 2: 2, 1: 2};

class MeshOptions {
  String mode; int mtu, kbps, hopLimit, maxCopies, futureSkewS, staleAfterS, rcptMax, maxChecks, maxNewPerMinPerPeer, reasmBytes, storeBytes;
  double rcptBatchS, helloEveryS;
  Map<int, int> ttlMin;
  MeshOptions({this.mode = 'cluster', this.mtu = 180, this.kbps = 160, this.hopLimit = 8, this.maxCopies = 4, this.futureSkewS = 120,
      this.staleAfterS = 1800, this.rcptBatchS = 10, this.rcptMax = 32, this.helloEveryS = 15, this.maxChecks = 3,
      this.maxNewPerMinPerPeer = 240, this.reasmBytes = 64 * 1024, this.storeBytes = 4 << 20, Map<int, int>? ttlMin})
      : ttlMin = {EvType.msg: 360, EvType.pos: 30, EvType.sos: 120, EvType.sosCancel: 120, EvType.rcpt: 60, EvType.keyrot: 1440, EvType.roster: 1440, EvType.presence: 10,
          EvType.app: 360, EvType.appState: 2, ...?ttlMin};
}

class Hooks {
  void Function(MeshNode, Envelope)? onPublish;
  void Function(MeshNode, Map<String, dynamic>)? onDisplay;
  void Function(MeshNode, String msg, String from)? onReceipt;
  void Function(MeshNode, String id, Session)? onCustody;
  void Function(MeshNode, Session, int mask)? onCheck;
  void Function(MeshNode, Session, String id)? onFragSent;
  void Function(MeshNode, Envelope, String code)? onInvalid;
  void Function(MeshNode, int role)? onRole;
  /// Jurnal §9: eveniment + câmpuri (fără text, chei sau adrese radio).
  void Function(String event, Map<String, Object?> f)? onTrace;
}

class _Item { final String id; int skip, next = 0; _Item(this.id, this.skip); }
class _Reasm { final int total, cnt; int mask = 0, hops; final Uint8List buf; double at; _Reasm(this.total, this.cnt, this.hops, this.at) : buf = Uint8List(total); }

class Session {
  final String peer; final double up; Frame? hello; int mtu; bool interestAll = false, gotSummary = false;
  Set<String> tags = {};
  final ctrl = <Uint8List>[]; final data = {for (final c in _classes) c: <_Item>[]}; final queued = <String>{};
  final deficit = {for (final c in _classes) c: 0};
  final peerHas = <String>{}, declinedByPeer = <String>{}, declinedByMe = <String>{}, cancelledHave = <String>{};
  final acks = <Uint8List>[]; final inv = <String, String>{}; final segIn = <int, Map<String, dynamic>>{}; int segSeq = 0;
  /// Identitatea (memberId hex) a telefonului de la celălalt capăt, aflată dintr-un eveniment primit direct de la autor.
  String? memberHex;
  int rr = 0; bool turn = false; int checks = 0; bool checkSent = false, activity = false; Frame? pendingCheck;
  double lastHello = -1e9, lastHelloRx = double.negativeInfinity; double? lastCheckAt, checkWindow; int? lastCutoff; int rateMin = -1, rateN = 0;
  int? syncedEpoch;
  final idsSeen = <int, Set<String>>{};
  int? advertisedDay, receivedDay, requestDay;
  double summaryDue, summaryDelay = 2, lastSummaryReply = double.negativeInfinity;
  Session(this.peer, this.up, this.mtu) : summaryDue = up + 2;
}

class MeshNode {
  final String name; final Identity me; final double Function() nowFn; final Uint8List Function(int) rng;
  final MeshOptions o; final Map<String, num> env; final Hooks hooks; late final EventStore store;
  final groups = <String, Group>{}; final sessions = <String, Session>{};
  final reasm = <String, _Reasm>{}; int reasmBytes = 0;
  final pendingRcpt = <String, ({List<Uint8List> ids, double since})>{};
  final custody = <String, Set<String>>{}; final fwdCount = <String, int>{};
  int role = Role.member; double roleSince = -1e9; final recentContacts = <String, double>{};
  late Uint8List eph; late double ephSince; bool ghost = false; int? _lastSweep;
  final stats = <String, dynamic>{'txBytes': 0, 'rxBytes': 0, 'dataTx': 0, 'ctrlTx': 0, 'roleChanges': 0, 'rejected': <String, int>{}, 'tx': <int, int>{}};
  Future<void> _chain = Future.value();
  /// Cheie de dispozitiv (Keychain/Keystore). Dacă există, cheile de grup se scriu cifrate în fișier.
  final Uint8List? localKey;
  void _tr(String e, Map<String, Object?> f) => hooks.onTrace?.call(e, f);
  static String corr(List<int> id) => hex(id.sublist(0, 6));

  MeshNode({required this.name, required this.me, List<Group> groups = const [], required Backend backend, required this.nowFn,
      Uint8List Function(int)? rng, MeshOptions? opts, Map<String, num>? env, Hooks? hooks, this.localKey})
      : rng = rng ?? randomBytes, o = opts ?? MeshOptions(), env = {'battery': 100, ...?env}, hooks = hooks ?? Hooks() {
    store = EventStore(backend, maxBytes: o.storeBytes);
    _loadGroups();
    for (final g in groups) { if (!this.groups.containsKey(g.gidHex)) _setGroup(g); }
    eph = this.rng(8); ephSince = now();
    ghost = store.getJSON('ghost') == true;
    for (final k in store.kv.keys.where((k) => k.startsWith('rcptq:')).toList()) {
      final j = store.getJSON(k); pendingRcpt[k.substring(6)] = (ids: [for (final h in j['ids']) unhex(h)], since: (j['since'] as num).toDouble());
    }
  }
  double now() => nowFn();
  int nowS() => nowFn().floor();
  Map<String, int> get rejected => stats['rejected'] as Map<String, int>;
  void _rej(String k) => rejected[k] = (rejected[k] ?? 0) + 1;

  /// Serializează operațiile asincrone pe nod.
  Future<T> _serial<T>(Future<T> Function() f) { final c = Completer<T>(); _chain = _chain.then((_) async { try { c.complete(await f()); } catch (e, st) { c.completeError(e, st); } }); return c.future; }

  // ---------- grupuri ----------
  void _setGroup(Group g) { groups[g.gidHex] = g; _saveGroup(g); }
  void _saveGroup(Group g) => _putGroupJson('group:${g.gidHex}', {
        'gid': g.gidHex, 'admin': hex(g.admin), 'cur': g.cur,
        'epochs': [for (final e in g.epochs.entries) [e.key, hex(e.value.key), e.value.start]],
        'members': [for (final m in g.members.entries) [m.key, hex(m.value.signPub), hex(m.value.dhPub), m.value.revokedAt]],
        'selfRevoked': g.selfRevoked, 'open': g.open,
      });
  void _putGroupJson(String k, Map<String, Object?> j) {
    if (localKey == null) return store.setJSON(k, j);
    store.setKV(k, cat([[0xE1], sealLocal(localKey!, utf8.encode(jsonEncode(j)))]));
  }
  dynamic _getGroupJson(String k) {
    final v = store.kv[k]!;
    if (v.isNotEmpty && v[0] == 0xE1) return jsonDecode(utf8.decode(openLocal(localKey!, v.sublist(1))));
    return store.getJSON(k);
  }
  void _loadGroups() {
    for (final k in store.kv.keys.where((k) => k.startsWith('group:'))) {
      final j = _getGroupJson(k);
      final g = Group(gid: unhex(j['gid']), admin: unhex(j['admin']), cur: j['cur'], selfRevoked: j['selfRevoked'] == true, open: j['open'] == true);
      for (final e in j['epochs']) { g.epochs[e[0]] = Epoch(unhex(e[1]), e[2]); }
      for (final m in j['members']) { g.members[m[0]] = Member(unhex(m[1]), unhex(m[2]), m[3]); }
      groups[j['gid']] = g;
    }
  }
  List<Group> myGroups() => groups.values.where((g) => !g.selfRevoked).toList();
  List<Uint8List> myTags() {
    final d = dayOf(nowS());
    final out = [for (final g in myGroups()) for (final ep in g.epochs.values) for (final day in [d, d - 1]) groupTag(ep.key, day)];
    return out.take(Limits.maxTags).toList();
  }
  ({int day, int n, Set<String> set})? _tagCache;
  ({Uint8List bloom, int k})? _bloomCache; int _bloomEpoch = -1, _bloomHeld = 0;
  ({int epoch, List<StoredEvent> list})? _byPrioCache;
  int _epochCount() => groups.values.fold(0, (a, g) => a + g.epochs.length + (g.selfRevoked ? 100 : 0));
  Set<String> myTagSet() {
    final d = dayOf(nowS());
    if (_tagCache != null && _tagCache!.day == d && _tagCache!.n == _epochCount()) return _tagCache!.set;
    _tagCache = (day: d, n: _epochCount(), set: myTags().map(hex).toSet());
    return _tagCache!.set;
  }
  bool isMine(Envelope e) => myTagSet().contains(hex(e.gtag));

  // ---------- API de aplicație ----------
  Future<String> _publish(Group g, int type, Uint8List body, {int seq = 0}) async {
    final n = nowS();
    final raw = await sealEvent(g: g, me: me, type: type, body: body, created: n, ttlMin: o.ttlMin[type]!, seq: seq, id: rng(16));
    final env = decodeEnvelope(raw);
    final r = store.put(env, hops: o.hopLimit, origin: true, now: n);
    if (r != 'stored') throw StateError('publicare eșuată: $r');
    hooks.onPublish?.call(this, env);
    _tr('create', {'msg': corr(env.id), 'kind': type, 'bytes': raw.length});
    _tr('ack', {'msg': corr(env.id), 'ack_kind': 'local'});
    _announce(env, null);
    return hex(env.id);
  }
  /// Mesaj: ID stabil, salvat (fsync) înainte să fie raportat aplicației.
  Future<String> sendMessage(String gid, String text) => _serial(() async {
        final id = await _publish(groups[gid]!, EvType.msg, msgBody(text));
        store.setJSON('msg:$id', {'from': hex(me.memberId), 'text': text, 'created': nowS(), 'gid': gid, 'mine': true});
        return id;
      });
  Future<String?> sendPosition(String gid, double lat, double lon, [int acc = 10]) => _serial(() async {
        if (ghost) return null;
        final last = (store.getJSON('seq:$gid') as int?) ?? 0;
        final seq = math.max(last + 1, nowS());
        store.setJSON('seq:$gid', seq);
        return _publish(groups[gid]!, EvType.pos, posBody(lat, lon, acc), seq: seq);
      });
  /// Prezență „sunt <nume>”: înlocuibilă; vecinii leagă astfel legătura radio de identitate.
  Future<String> sendPresence(String gid, String name) => _serial(() async {
        final last = (store.getJSON('pseq:$gid') as int?) ?? 0; final seq = math.max(last + 1, nowS());
        store.setJSON('pseq:$gid', seq);
        return _publish(groups[gid]!, EvType.presence, Uint8List.fromList(utf8.encode(name.length > 32 ? name.substring(0, 32) : name)), seq: seq);
      });
  /// Pachet opac al aplicației (deja criptat de ea): imuabil, fără confirmare de primire.
  Future<String> sendApp(String gid, Uint8List bytes) => _serial(() => _publish(groups[gid]!, EvType.app, bytes));
  /// Starea curentă a aplicației (poziții, beacon): înlocuiește starea anterioară a acestui telefon la fiecare hop.
  Future<String> sendAppState(String gid, Uint8List bytes) => _serial(() async {
        final last = (store.getJSON('aseq:$gid') as int?) ?? 0; final seq = math.max(last + 1, nowS());
        store.setJSON('aseq:$gid', seq);
        return _publish(groups[gid]!, EvType.appState, bytes, seq: seq);
      });
  Future<String> sendSos(String gid, [int code = 1]) => _serial(() async {
        final id = await _publish(groups[gid]!, EvType.sos, Uint8List.fromList([code]));
        store.setJSON('sos:$id', {'from': hex(me.memberId), 'created': nowS(), 'active': true});
        return id;
      });
  Future<String> cancelSos(String gid, String sosId) => _serial(() async { _applySosCancel(sosId); return _publish(groups[gid]!, EvType.sosCancel, unhex(sosId)); });
  void setGhost(bool on) {
    ghost = on; store.setJSON('ghost', on);
    if (on) { for (final e in store.events.values.toList()) { if (e.origin && e.env.type == EvType.pos) store.delete(hex(e.env.id), 6); } }
  }
  /// Adminul adaugă un membru asociat offline (QR) și propagă rosterul semnat celorlalți membri.
  Future<String> addMemberAndAnnounce(String gid, Uint8List signPub, Uint8List dhPub) => _serial(() async {
        final g = groups[gid]!; g.members[hex(memberIdOf(signPub))] = Member(signPub, dhPub); _saveGroup(g); _tagCache = null;
        return _publish(g, EvType.roster, rosterBody(g));
      });
  /// Grup nou creat local (admin = eu).
  Group createGroup() { final g = newGroup(me, nowS(), rng); _setGroup(g); _tagCache = null; return g; }
  void joinGroup(Group g) { _setGroup(g); _tagCache = null; }
  void saveGroup(Group g) => _saveGroup(g);
  Future<String> revoke(String gid, List<Uint8List> memberIds) => _serial(() async {
        final g = groups[gid]!;
        final body = await buildKeyRotation(g, me, memberIds, nowS(), rng);
        final id = await _publish(g, EvType.keyrot, body);
        await applyKeyRotation(g, me, me.memberId, body); _saveGroup(g);
        return id;
      });
  Map<String, dynamic> status(String id) => {
        'saved': store.has(id) || store.getJSON('msg:$id') != null,
        'custody': custody[id]?.length ?? 0,
        'receipts': [...?(store.getJSON('rcpt:$id') as List?)],
      };
  List<Map<String, dynamic>> messages() {
    final out = [for (final k in store.kv.keys.where((k) => k.startsWith('msg:'))) {'id': k.substring(4), ...(store.getJSON(k) as Map<String, dynamic>)}];
    out.sort((a, b) { final d = (a['created'] as int) - (b['created'] as int); return d != 0 ? d : (a['id'] as String).compareTo(b['id']); });
    return out;
  }
  Map<String, dynamic>? position(String gid, String member) {
    final p = store.getJSON('pos:$gid:$member'); if (p == null) return null;
    return {...p, 'stale': nowS() - (p['created'] as int) > o.staleAfterS};
  }
  List<String> activeSos() => [for (final k in store.kv.keys.where((k) => k.startsWith('sos:'))) if (store.getJSON(k)['active'] == true) k.substring(4)];

  // ---------- ingestie ----------
  bool _wantsForeign() => o.mode != 'cluster' || role != Role.member;
  bool _rateOk(Session s) { final m = (now() / 60).floor(); if (s.rateMin != m) { s.rateMin = m; s.rateN = 0; } return ++s.rateN <= o.maxNewPerMinPerPeer; }
  void _reject(String why, Session? from, Envelope env, int reason) {
    _rej(why);
    if (from != null) { from.declinedByMe.add(hex(env.id)); _ctrl(from, {'t': FrType.cancel, 'reason': reason, 'ids': [env.id]}); }
  }
  Future<void> _ingest(Envelope env, int hops, Session? from) async {
    final n = nowS(); final id = hex(env.id);
    if (env.created > n + o.futureSkewS) return _reject('future', from, env, CancelReason.declined);
    if (env.expiresAt < n) return _reject('expired', from, env, CancelReason.expired);
    final mine = isMine(env);
    if (!mine && !_wantsForeign()) return _reject('not_interested', from, env, CancelReason.declined);
    if (from != null && !_rateOk(from)) return _reject('rate', from, env, CancelReason.noSpace);
    Opened? opened;
    if (mine) {
      try { opened = await openEvent(env, myGroups(), n); } catch (e) {
        final code = e is CryptoError ? e.code : 'open'; _rej(code);
        if (from != null) { from.peerHas.add(id); from.declinedByMe.add(id); }
        hooks.onInvalid?.call(this, env, code);
        return;
      }
    }
    final r = store.put(env, hops: hops, now: n, isForeign: !mine);
    if (r == 'no_space') return _reject('no_space', from, env, CancelReason.noSpace);
    if (r == 'stale') { _rej('stale'); if (from != null) _ctrl(from, {'t': FrType.cancel, 'reason': CancelReason.superseded, 'ids': [env.id]}); return; }
    if (r != 'stored') return;
    if (from != null) { if (o.mode != 'flood') from.acks.add(env.id); from.peerHas.add(id); }
    _tr('store', {'msg': corr(env.id), 'peer': from?.peer, 'kind': env.type, 'mine': mine});
    if (opened != null && from != null && hops == o.hopLimit - 1) from.memberHex = hex(opened.senderId);   // primit direct de la autor
    if (opened != null) await _deliverLocal(env, opened, via: from?.peer, hops: hops);
    _announce(env, from);
  }
  Future<void> _deliverLocal(Envelope env, Opened op, {String? via, int hops = 0}) async {
    final id = hex(env.id), gid = op.g.gidHex, from = hex(op.senderId);
    if (beq(op.senderId, me.memberId)) return;
    switch (env.type) {
      case EvType.msg:
        if (store.getJSON('msg:$id') != null) return;
        final text = utf8.decode(op.body, allowMalformed: true);
        store.setJSON('msg:$id', {'from': from, 'text': text, 'created': env.created, 'gid': gid});
        _queueRcpt(gid, env.id);
        _tr('display', {'msg': corr(env.id), 'kind': env.type});
        hooks.onDisplay?.call(this, {'type': 'msg', 'id': id, 'from': from, 'gid': gid, 'text': text, 'created': env.created, 'via': via, 'direct': hops == o.hopLimit - 1});
      case EvType.pos:
        final k = 'pos:$gid:$from'; final cur = store.getJSON(k);
        if (cur != null && (cur['seq'] as int) >= env.seq) { _rej('pos_old'); return; }
        final p = parsePos(op.body);
        store.setJSON(k, {'seq': env.seq, 'created': env.created, 'lat': p.lat, 'lon': p.lon, 'acc': p.acc});
        hooks.onDisplay?.call(this, {'type': 'pos', 'id': id, 'from': from, 'gid': gid, 'seq': env.seq, 'created': env.created});
      case EvType.sos:
        if (store.getJSON('sos:$id') != null) return;
        final cancelled = store.getJSON('sosc:$id') != null;
        store.setJSON('sos:$id', {'from': from, 'created': env.created, 'active': !cancelled});
        hooks.onDisplay?.call(this, {'type': 'sos', 'id': id, 'from': from, 'gid': gid, 'active': !cancelled, 'created': env.created});
      case EvType.presence:
        final k = 'pres:$gid:$from'; final cur = store.getJSON(k);
        if (cur != null && (cur['seq'] as int) >= env.seq) return;
        final nm = utf8.decode(op.body, allowMalformed: true);
        store.setJSON(k, {'seq': env.seq, 'created': env.created, 'name': nm});
        hooks.onDisplay?.call(this, {'type': 'presence', 'id': id, 'from': from, 'gid': gid, 'name': nm, 'created': env.created, 'via': via, 'direct': hops == o.hopLimit - 1});
      case EvType.app:
        // Fără intrare în KV: depozitul respinge deja dublurile după ID, iar aplicația își ține propriul istoric.
        hooks.onDisplay?.call(this, {'type': 'app', 'id': id, 'from': from, 'gid': gid, 'data': op.body, 'created': env.created, 'via': via, 'direct': hops == o.hopLimit - 1});
      case EvType.appState:
        final k = 'apps:$gid:$from'; final cur = store.getJSON(k);
        if (cur != null && (cur as int) >= env.seq) { _rej('state_old'); return; }
        store.setJSON(k, env.seq);
        hooks.onDisplay?.call(this, {'type': 'appState', 'id': id, 'from': from, 'gid': gid, 'data': op.body, 'seq': env.seq, 'created': env.created, 'via': via, 'direct': hops == o.hopLimit - 1});
      case EvType.sosCancel:
        _applySosCancel(hex(op.body.sublist(0, 16)));
      case EvType.rcpt:
        for (final mid in parseIds(op.body)) {
          final m = store.getJSON('msg:${hex(mid)}'); if (m == null || m['mine'] != true) continue;
          final k = 'rcpt:${hex(mid)}'; final set = <String>{...?(store.getJSON(k) as List?)?.cast<String>()};
          if (!set.add(from)) continue;
          store.setJSON(k, set.toList()); hooks.onReceipt?.call(this, hex(mid), from);
          _tr('ack', {'msg': corr(mid), 'ack_kind': 'recipient'});
        }
      case EvType.keyrot:
        if (await applyKeyRotation(op.g, me, op.senderId, op.body) || op.g.selfRevoked) _saveGroup(op.g);
      case EvType.roster:
        if (applyRoster(op.g, op.senderId, op.body) > 0) { _saveGroup(op.g); _tagCache = null; }
    }
  }
  void _applySosCancel(String sosId) {
    // Tombstone cu orizont de expirare (TTL SOS + marjă de ceas înainte).
    store.setJSON('sosc:$sosId', nowS() + o.ttlMin[EvType.sos]! * 60 + o.futureSkewS);
    final s = store.getJSON('sos:$sosId'); if (s != null && s['active'] == true) store.setJSON('sos:$sosId', {...s, 'active': false});
  }
  void _queueRcpt(String gid, Uint8List msgId) {
    final q = pendingRcpt[gid] ?? (ids: <Uint8List>[], since: now()); q.ids.add(msgId); pendingRcpt[gid] = q;
    store.setJSON('rcptq:$gid', {'ids': q.ids.map(hex).toList(), 'since': q.since});
    if (q.ids.length >= o.rcptMax) unawaited(_flushRcpt(gid)); // paritate cu JS: nu lăsa lotul să crească peste limită între tick-uri
  }
  Future<void> _flushRcpt(String gid) async {
    final q = pendingRcpt.remove(gid); if (q == null || q.ids.isEmpty) return;
    store.delKV('rcptq:$gid');
    try {
      await _publish(groups[gid]!, EvType.rcpt, idsBody(q.ids));
    } catch (_) {
      // Publicarea a eșuat (ex. no_space): re-pune confirmările în coadă în loc să le pierdem.
      final cur = pendingRcpt[gid] ?? (ids: <Uint8List>[], since: q.since);
      cur.ids.insertAll(0, q.ids); pendingRcpt[gid] = cur;
      store.setJSON('rcptq:$gid', {'ids': cur.ids.map(hex).toList(), 'since': cur.since});
    }
  }

  // ---------- sesiuni ----------
  /// [mtu]: dimensiunea utilă negociată de transport pe această legătură (ex. ATT MTU − 3 pentru BLE).
  Session linkUp(String peer, {int? mtu}) {
    final s = Session(peer, now(), math.max(Limits.minMtu, math.min(o.mtu, mtu ?? o.mtu))); sessions[peer] = s;
    _tr('link_up', {'peer': peer});
    _sendHello(s);
    if (o.mode != 'flood' && reasm.isNotEmpty) {
      _ctrl(s, {'t': FrType.req, 'items': [for (final e in reasm.entries.take(100)) {'id': unhex(e.key), 'have': e.value.mask}]});
    }
    if (o.mode == 'flood') { for (final e in store.events.values) { _enqueue(s, e.env, 0); } } else { _sendSummary(s, null); }
    return s;
  }
  void linkDown(String peer) { final s = sessions.remove(peer); if (s != null) _tr('link_down', {'peer': peer}); if (s?.hello != null) recentContacts[hex(s!.hello!['eph'])] = now(); }
  void _sendHello(Session s) {
    _ctrl(s, {'t': FrType.hello, 'verMin': kVersion, 'verMax': kVersion, 'caps': 7, 'eph': eph, 'mtu': s.mtu, 'kbps': o.kbps,
      'battery': (env['battery']!).round(), 'storeFree': math.max(0, (100 * (1 - store.bytes / store.maxBytes)).round()),
      'load': math.min(255, _queuedTotal()), 'contacts': math.min(255, _contactCount()), 'stableS': math.min(65535, _stableS().round()), 'role': role});
    s.lastHello = now();
  }
  void _sendSummary(Session s, String? check, [int? forcedCutoff]) {
    final all = _wantsForeign();
    if (check != null) {
      final cutoff = forcedCutoff ?? nowS() - 10; s.lastCutoff = cutoff;
      final ids = _comparable(s, cutoff); final b = buildBuckets(ids);
      final fp = Uint8List(8); for (final x in b) { for (var i = 0; i < 8; i++) { fp[i] ^= (x['fp'] as Uint8List)[i]; } }
      final full = check == 'full';
      _ctrl(s, {'t': FrType.summary, 'flags': _sfCheck | (all ? _sfAll : 0), 'tags': <Uint8List>[], 'held': ids.length, 'cutoff': cutoff, 'k': 0,
        'bloom': full ? Uint8List(0) : fp, 'buckets': full ? b : []});
      if (!full) {
        // Lost replies must not exhaust reconciliation for the entire session.
        final t = now();
        final start = s.checkWindow;
        if (start == null || t < start || t - start >= 30) {
          s.checkWindow = t;
          s.checks = 0;
        }
        s.checkSent = true; s.checks++; s.lastCheckAt = t;
      }
      return;
    }
    s.advertisedDay = dayOf(nowS());
    // Bloom global memoizat pe store.epoch (paritate cu JS): refolosit de toate sesiunile între modificări.
    if (_bloomEpoch != store.epoch) {
      final ids = [for (final e in store.events.values) e.env.id];
      _bloomCache = buildBloom(ids); _bloomHeld = ids.length; _bloomEpoch = store.epoch;
    }
    _ctrl(s, {'t': FrType.summary, 'flags': _sfBloom | (all ? _sfAll : 0), 'tags': all ? <Uint8List>[] : myTags(), 'held': _bloomHeld, 'k': _bloomCache!.k, 'bloom': _bloomCache!.bloom, 'buckets': []});
  }
  List<Uint8List> _comparable(Session s, [int? cutoff]) {
    final n = nowS();
    return [
      for (final e in store.events.entries)
        if (!(e.value.env.expiresAt < n || s.declinedByPeer.contains(e.key)) && e.value.env.slot == null &&
            (cutoff == null || e.value.env.created < cutoff) && _peerWants(s, e.value)) e.value.env.id
    ];
  }
  bool _peerWants(Session s, StoredEvent e) {
    if (s.tags.contains(hex(e.env.gtag))) return true;
    if (!s.interestAll) return false;
    if (isMine(e.env) || e.origin) return true;
    return e.hops > 0 && (fwdCount[hex(e.env.id)] ?? 0) < o.maxCopies;
  }

  Future<void> receive(String peer, Uint8List bytes) => _serial(() => _receive(peer, bytes));
  Future<void> _receive(String peer, Uint8List bytes) async {
    final s = sessions[peer]; if (s == null) return;
    stats['rxBytes'] += bytes.length;
    Frame f; try { f = decodeFrame(bytes); } catch (_) { _rej('bad_frame'); return; }
    _tr('rx', {'peer': peer, 'bytes': bytes.length, 'traffic': f['t'] == FrType.data ? 'data' : 'control', if (f['t'] == FrType.data) 'msg': corr(f['id'])});
    try { await _onFrame(s, f); } on CodecError { _rej('bad_frame'); } on RangeError { _rej('bad_frame'); }
  }
  Future<void> _onFrame(Session s, Frame f) async {
    switch (f['t']) {
      case FrType.seg:
        final st = s.segIn[f['seq']] ?? {'cnt': f['cnt'], 'parts': List<Uint8List?>.filled(f['cnt'], null), 'n': 0};
        final parts = st['parts'] as List<Uint8List?>;
        if (st['cnt'] != f['cnt'] || parts[f['idx']] != null) return;
        parts[f['idx']] = f['bytes']; st['n'] = (st['n'] as int) + 1; s.segIn[f['seq']] = st;
        if (s.segIn.length > 8) s.segIn.remove(s.segIn.keys.first);
        if (st['n'] == st['cnt']) { s.segIn.remove(f['seq']); await _receive(s.peer, cat(parts.cast<Uint8List>())); }
      case FrType.hello:
        if (f['verMax'] < kVersion || f['verMin'] > kVersion) { linkDown(s.peer); return; }
        s.lastHelloRx = now();
        // Alt id efemer pe o sesiune deja salutată: aplicația vecinului a repornit în spatele unei legături
        // radio rămase deschise și nu mai știe nimic din această sesiune. O luăm de la capăt, ca la o
        // legătură nouă, astfel încât primește imediat HELLO și SUMMARY. Fără cadre noi pe fir.
        final before = s.hello;
        if (before != null && !beq(before['eph'] as Uint8List, f['eph'] as Uint8List)) {
          final mtu = s.mtu; linkDown(s.peer);
          s = linkUp(s.peer, mtu: mtu);
          s.lastHelloRx = now(); // re-marchează: linkUp a creat o sesiune nouă, cu lastHelloRx la -inf
          _tr('session_restart', {'peer': s.peer});
        }
        s.hello = f; s.mtu = math.max(Limits.minMtu, math.min(s.mtu, f['mtu'] as int)); _updateRole();
        _tr('discover', {'peer': s.peer, 'peer_eph': hex(f['eph']).substring(0, 8)});
      case FrType.summary:
        if ((f['flags'] as int) & _sfCheck != 0) { s.pendingCheck = f; _maybeCheck(s); return; }
        // Compare only the peer's advertised tags during the skew window.
        final today = dayOf(nowS());
        final tags = (f['tags'] as List).map((t) => hex(t)).toSet();
        final unchanged = s.receivedDay == today - 1 && nowS() % kDay < 120 &&
            tags.isNotEmpty && tags.length == s.tags.length && s.tags.containsAll(tags);
        if (!unchanged) s.receivedDay = today;
        s.ctrl.removeWhere((b) => b[1] == FrType.req && b[2] == 0);
        final initial = !s.gotSummary;
        s.interestAll = (f['flags'] as int) & _sfAll != 0; s.tags = tags; s.gotSummary = true;
        s.checks = 0; s.checkSent = false;
        // CHECK excludes the newest ten seconds. The mobile app also
        // carries SOS inside opaque app events, indistinguishable from chat.
        final urgent = <String>[], app = <String>[];
        final cutoff = nowS() - 10;
        for (final e in _byPrio()) {
          final id = hex(e.env.id);
          if (s.peerHas.contains(id) || s.declinedByPeer.contains(id)) continue;
          if (bloomHas(f['bloom'], f['k'], e.env.id)) {
            final type = e.env.type;
            if (initial && e.env.created >= cutoff &&
                (type == EvType.sos || type == EvType.sosCancel || type == EvType.app) &&
                _peerWants(s, e)) {
              final probes = type == EvType.app ? app : urgent;
              probes.add(id);
              if (probes.length > 8) probes.removeAt(0);
            }
            continue;
          }
          if (_peerWants(s, e)) _enqueue(s, e.env, 0);
        }
        // Preserve explicit SOS priority even in a mixed journal.
        for (final id in urgent.followedBy(app.reversed).take(8)) {
          s.inv[id] = id;
        }
      case FrType.req:
        // Empty REQ asks for the initial inventory, never for a CHECK.
        if ((f['items'] as List).isEmpty) {
          if (o.mode != 'flood' && now() - s.lastSummaryReply >= 2 &&
              !s.ctrl.any((b) => b[1] == FrType.summary && b[2] & _sfCheck == 0)) {
            s.lastSummaryReply = now();
            _sendSummary(s, null);
          }
          return;
        }
        for (final it in f['items']) { final e = store.get(hex(it['id'])); if (e != null) _enqueue(s, e.env, it['have'], force: true); }
      case FrType.inv:
        final want = <Map<String, dynamic>>[];
        for (final it in f['items']) {
          final id = hex(it['id']); s.peerHas.add(id);
          if (store.known(id) || s.declinedByMe.contains(id)) continue;
          if (!myTagSet().contains(hex(it['gtag'])) && !_wantsForeign()) continue;
          want.add({'id': it['id'], 'have': reasm[id]?.mask ?? 0});
        }
        for (var i = 0; i < want.length; i += 100) { _ctrl(s, {'t': FrType.req, 'items': want.sublist(i, math.min(want.length, i + 100))}); }
      case FrType.data:
        await _onData(s, f);
      case FrType.ack:
        for (final id in f['ids'] as List<Uint8List>) {
          final h = hex(id); s.peerHas.add(h);
          // Cheie de custodie stabilă: id-ul efemer al vecinului, nu cheia de conexiune (evită dubla numărare la reconectare).
          final who = s.hello != null ? hex(s.hello!['eph'] as Uint8List) : s.peer;
          (custody[h] ??= {}).add(who);
          _tr('ack', {'msg': corr(id), 'ack_kind': 'custody', 'peer': s.peer});
          if (s.interestAll && s.tags.isEmpty) fwdCount[h] = (fwdCount[h] ?? 0) + 1;
          hooks.onCustody?.call(this, h, s);
        }
      case FrType.cancel:
        for (final id in f['ids'] as List<Uint8List>) {
          final h = hex(id);
          if (f['reason'] == CancelReason.declined || f['reason'] == CancelReason.noSpace) { s.declinedByPeer.add(h); } else { s.peerHas.add(h); }
          s.queued.remove(h);
        }
      case FrType.idsreq:
        final ids = _comparable(s, s.lastCutoff);
        for (var b = 0; b < Limits.buckets; b++) {
          if ((f['mask'] as int) & (1 << b) == 0) continue;
          final inB = ids.where((id) => bucketOf(id) == b).toList();
          if (inB.isEmpty) _ctrl(s, {'t': FrType.ids, 'bucket': b, 'last': true, 'ids': <Uint8List>[]});
          for (var i = 0; i < inB.length; i += 64) { _ctrl(s, {'t': FrType.ids, 'bucket': b, 'last': i + 64 >= inB.length, 'ids': inB.sublist(i, math.min(inB.length, i + 64))}); }
        }
      case FrType.ids:
        final want = <Map<String, dynamic>>[];
        final seen = s.idsSeen[f['bucket']] ??= {};
        for (final id in f['ids'] as List<Uint8List>) {
          final h = hex(id); s.peerHas.add(h); seen.add(h);
          if (!store.known(h) && !s.declinedByMe.contains(h)) want.add({'id': id, 'have': reasm[h]?.mask ?? 0});
        }
        if (f['last'] == true) {
          for (final id in _comparable(s, s.lastCutoff)) { if (bucketOf(id) == f['bucket'] && !seen.contains(hex(id))) _enqueue(s, store.get(hex(id))!.env, 0); }
          s.idsSeen.remove(f['bucket']);
        }
        for (var i = 0; i < want.length; i += 100) { _ctrl(s, {'t': FrType.req, 'items': want.sublist(i, math.min(want.length, i + 100))}); }
    }
  }
  void _maybeCheck(Session s) {
    if (s.pendingCheck == null || _dataPending(s)) return;
    final f = s.pendingCheck!; s.pendingCheck = null;
    final ids = _comparable(s, f['cutoff'] as int?); final mine = buildBuckets(ids);
    if ((f['buckets'] as List).isEmpty) {
      final fp = Uint8List(8); for (final x in mine) { for (var i = 0; i < 8; i++) { fp[i] ^= (x['fp'] as Uint8List)[i]; } }
      final same = f['held'] == ids.length && beq(fp, f['bloom']);
      // Egalitate „finală” doar dacă nimic recent nu mai poate intra în setul comparabil peste pragul cutoff.
      if (same) { s.checks = 0; if (nowS() - store.lastChangeS >= 15) s.syncedEpoch = store.epoch; }
      hooks.onCheck?.call(this, s, same ? 0 : -1);
      if (!same && s.checks <= o.maxChecks) _sendSummary(s, 'full', f['cutoff'] as int?);
      return;
    }
    final mask = diffBuckets(mine, (f['buckets'] as List).cast<Map>());
    hooks.onCheck?.call(this, s, mask);
    if (mask != 0 && s.checks <= o.maxChecks) _ctrl(s, {'t': FrType.idsreq, 'mask': mask});
  }
  Future<void> _onData(Session s, Frame f) async {
    final id = hex(f['id']); s.activity = true;
    if (store.known(id)) {
      if (o.mode != 'flood' && s.cancelledHave.add(id)) _ctrl(s, {'t': FrType.cancel, 'reason': CancelReason.have, 'ids': [f['id']]});
      stats['dupFrames'] = (stats['dupFrames'] ?? 0) + 1; _tr('duplicate', {'msg': corr(f['id']), 'peer': s.peer}); return;
    }
    final total = f['total'] as int, cnt = f['cnt'] as int, idx = f['idx'] as int;
    var r = reasm[id];
    if (r == null) {
      if (reasmBytes + total > o.reasmBytes) _evictReasm(total);
      r = reasm[id] = _Reasm(total, cnt, f['hops'], now()); reasmBytes += total;
    }
    if (r.total != total || r.cnt != cnt) return;
    if (r.mask & (1 << idx) != 0) { stats['dupFrames'] = (stats['dupFrames'] ?? 0) + 1; return; }
    r.buf.setAll(idx * Limits.frag, f['chunk']); r.mask |= 1 << idx; r.hops = math.min(r.hops, f['hops'] as int); r.at = now();
    if (r.mask != (1 << r.cnt) - 1) return;
    reasm.remove(id); reasmBytes -= r.total;
    Envelope env; try { env = decodeEnvelope(r.buf); } catch (_) { _rej('bad_env'); return; }
    if (!beq(env.id, f['id'])) { _rej('bad_env'); return; }
    await _ingest(env, math.max(0, r.hops - 1), s);
  }
  void _evictReasm(int need) {
    final byAge = reasm.entries.toList()..sort((a, b) => a.value.at.compareTo(b.value.at));
    for (final e in byAge) { if (reasmBytes + need <= o.reasmBytes) break; reasm.remove(e.key); reasmBytes -= e.value.total; }
  }

  // ---------- cozi și programare ----------
  void _ctrl(Session s, Frame f) {
    // Replace unsent presence in place, keeping handshake order.
    if (f['t'] == FrType.hello) {
      final i = s.ctrl.indexWhere((frame) => frame[1] == FrType.hello);
      if (i >= 0) { s.ctrl[i] = encodeFrame(f); return; }
    }
    s.ctrl.add(encodeFrame(f));
  }
  void _enqueue(Session s, Envelope env, int skip, {bool force = false}) {
    final id = hex(env.id);
    if (s.queued.contains(id)) {
      if (force) { for (final it in s.data[prioOf(env.type)]!) { if (it.id == id) { it.skip = skip; it.next = 0; } } }
      return;
    }
    if (!force && s.peerHas.contains(id)) return;
    s.queued.add(id); s.data[prioOf(env.type)]!.add(_Item(id, skip));
  }
  void _announce(Envelope env, Session? except) {
    final id = hex(env.id);
    for (final s in sessions.values) {
      if (identical(s, except) || (!s.gotSummary && o.mode != 'flood')) continue;
      if (s.peerHas.contains(id)) continue;
      if (o.mode == 'flood') { _enqueue(s, env, 0); continue; }
      if (!_peerWants(s, store.get(id)!)) continue;
      if (except != null) _tr('forward', {'msg': corr(env.id), 'peer': s.peer});
      if (s.tags.contains(hex(env.gtag)) && prioOf(env.type) >= 3) { _enqueue(s, env, 0); continue; }
      s.inv[env.slot == null ? id : hex(env.slot!)] = id;
    }
  }
  List<StoredEvent> _byPrio() {
    if (_byPrioCache?.epoch != store.epoch) {
      _byPrioCache = (epoch: store.epoch, list: store.events.values.toList()..sort((a, b) { final d = prioOf(b.env.type) - prioOf(a.env.type); return d != 0 ? d : a.recvAt - b.recvAt; }));
    }
    return _byPrioCache!.list;
  }
  bool _dataPending(Session s) => s.data.values.any((q) => q.isNotEmpty);
  int _queuedTotal() => sessions.values.fold(0, (a, s) => a + s.data.values.fold(0, (b, q) => b + q.length));

  List<Uint8List> pull(String peer, int budget) {
    final s = sessions[peer]; if (s == null) return [];
    final out = <Uint8List>[]; var used = 0;
    bool emit(Uint8List buf, bool isData, int t) {
      final frames = buf.length > s.mtu ? _segment(s, buf) : [buf];
      final len = frames.fold(0, (a, b) => a + b.length);
      if (used + len > budget) return false;
      out.addAll(frames); used += len; stats['txBytes'] += len;
      final tx = stats['tx'] as Map<int, int>; tx[t] = (tx[t] ?? 0) + len;
      if (isData) { stats['dataTx'] += len; s.activity = true; } else { stats['ctrlTx'] += len; }
      _tr('tx', {'peer': s.peer, 'bytes': len, 'traffic': isData ? 'data' : 'control', if (isData) 'msg': corr(buf.sublist(2, 18))});
      return true;
    }
    // Keep unsent control segments for the next BLE batch, in sequence.
    bool drainControl() {
      while (s.ctrl.isNotEmpty) {
        final first = s.ctrl.first;
        if (first.length > s.mtu) {
          s.ctrl.replaceRange(0, 1, _segment(s, first));
          continue;
        }
        if (!emit(first, false, first[1])) return false;
        s.ctrl.removeAt(0);
      }
      return true;
    }
    // Header + IDs must fit the decoder's 64-segment limit.
    final ackLimit = math.min(255, (64 * (s.mtu - kSegOverhead) - 4) ~/ 16);
    if (s.acks.isNotEmpty) { final n = math.min(ackLimit, s.acks.length); _ctrl(s, {'t': FrType.ack, 'kind': 1, 'ids': s.acks.sublist(0, n)}); s.acks.removeRange(0, n); }
    if (!drainControl()) return out;
    // Keep replaceable state mutable until the first frame fits the link.
    if (s.inv.isNotEmpty) {
      final items = <Frame>[];
      final keys = <String>[];
      final t = nowS();
      for (final entry in s.inv.entries) {
        keys.add(entry.key);
        final id = entry.value;
        final e = store.get(id);
        if (e == null || e.env.expiresAt < t || s.peerHas.contains(id) || s.declinedByPeer.contains(id)) continue;
        items.add({'id': e.env.id, 'gtag': e.env.gtag, 'type': e.env.type});
        if (items.length == 100) break;
      }
      if (items.isNotEmpty) {
        final frame = encodeFrame({'t': FrType.inv, 'items': items});
        if (used + math.min(frame.length, s.mtu) > budget) return out;
        s.ctrl.add(frame);
      }
      for (final key in keys) { s.inv.remove(key); }
      if (!drainControl()) return out;
    }
    var idle = 0;
    while (idle < _classes.length) {
      final c = _classes[s.rr]; final q = s.data[c]!;
      if (!s.turn) {
        if (q.isEmpty) { s.deficit[c] = 0; s.rr = (s.rr + 1) % _classes.length; idle++; continue; }
        s.deficit[c] = s.deficit[c]! + _weight[c]! * (Limits.frag + 32); s.turn = true;
      }
      var sent = false;
      while (q.isNotEmpty) {
        final it = q.first; final e = store.get(it.id);
        if (e == null || e.env.expiresAt < nowS() || !s.queued.contains(it.id) || s.peerHas.contains(it.id)) { q.removeAt(0); s.queued.remove(it.id); continue; }
        final cnt = fragmentCount(e.raw.length);
        while (it.next < cnt && it.skip & (1 << it.next) != 0) { it.next++; }
        if (it.next >= cnt) { q.removeAt(0); s.queued.remove(it.id); continue; }
        final fr = encodeFrame(fragment(e.env.id, e.raw, e.hops, ~(1 << it.next) & 0xffff).first);
        if (fr.length > s.deficit[c]!) break;
        if (!emit(fr, true, FrType.data)) return out;
        s.deficit[c] = s.deficit[c]! - fr.length; it.next++; sent = true;
        hooks.onFragSent?.call(this, s, it.id);
      }
      if (q.isEmpty) s.deficit[c] = 0;
      s.turn = false; s.rr = (s.rr + 1) % _classes.length;
      idle = sent ? 0 : idle + 1;
    }
    if (o.mode != 'flood' && s.gotSummary && !s.checkSent) {
      _sendSummary(s, 'lite');
      if (!drainControl()) return out;
    }
    _maybeCheck(s);
    return out;
  }
  List<Uint8List> _segment(Session s, Uint8List buf) {
    final n = s.mtu - kSegOverhead; final cnt = (buf.length + n - 1) ~/ n; final seq = s.segSeq = (s.segSeq + 1) & 0xffff;
    return [for (var i = 0; i < cnt; i++) encodeFrame({'t': FrType.seg, 'seq': seq, 'idx': i, 'cnt': cnt, 'bytes': Uint8List.sublistView(buf, i * n, math.min(buf.length, (i + 1) * n))})];
  }

  // ---------- timp ----------
  Future<void> tick() => _serial(() async {
        final t = now();
        for (final gid in pendingRcpt.keys.toList()) {
          final q = pendingRcpt[gid]!;
          if (t - q.since >= o.rcptBatchS || q.ids.length >= o.rcptMax) await _flushRcpt(gid);
        }
        // A suspended phone may skip every exact minute boundary.
        final minute = (t / 60).floor();
        if (_lastSweep != minute) {
          _lastSweep = minute; store.sweep(nowS());
          // Curăță tombstone-urile de anulare SOS expirate (altfel KV creșteau nelimitat).
          final ns = nowS();
          for (final k in store.kv.keys.toList()) { if (k.startsWith('sosc:')) { final exp = store.getJSON(k); if (exp is int && exp < ns) store.delKV(k); } }
        }
        if (t - ephSince > 900 && sessions.isEmpty) { eph = rng(8); ephSince = t; }
        for (final s in sessions.values) {
          // A filtered peer needs fresh daily tags even on a continuous link.
          final day = dayOf(nowS());
          if (!_wantsForeign() && s.advertisedDay != day) _sendSummary(s, null);
          final stale = s.gotSummary && !s.interestAll && s.receivedDay != day;
          if (stale && s.requestDay != day) {
            s.requestDay = day;
            s.summaryDue = t + 2;
            s.summaryDelay = 2;
          }
          if (o.mode != 'flood' && (!s.gotSummary || stale) && t >= s.summaryDue) {
            if (!s.ctrl.any((b) => b[1] == FrType.req && b[2] == 0)) {
              _ctrl(s, {'t': FrType.req, 'items': []});
            }
            s.summaryDelay = math.min(30, s.summaryDelay * 2);
            s.summaryDue = t + s.summaryDelay;
          }
          if (t - s.lastHello >= o.helloEveryS) _sendHello(s);
          if (s.checkSent && !_dataPending(s)) {
            final diverged = store.epoch != s.syncedEpoch;
            final recent = nowS() - store.lastChangeS < 15;
            final sinceCheck = t - (s.lastCheckAt ?? -1e9);
            final elapsed = sinceCheck < 0 ? double.infinity : sinceCheck; // ceas dat înapoi ⇒ „a trecut timp”
            if (s.activity || ((diverged || recent) && elapsed >= 30) || elapsed >= 120) {
              s.activity = false; s.checkSent = false;
            }
          }
        }
        recentContacts.removeWhere((_, v) => t - v > 600);
        _updateRole();
      });
  int _contactCount() => recentContacts.length + sessions.length;
  double _stableS() { final up = sessions.values.map((s) => now() - s.up).toList()..sort(); return up.isEmpty ? 0 : up[up.length ~/ 2]; }
  double selfScore() => scoreOf(battery: env['battery']!.round(), storeFree: (100 * (1 - store.bytes / store.maxBytes)).round(), load: _queuedTotal(), contacts: _contactCount(), stableS: _stableS());
  void _updateRole() {
    if (o.mode != 'cluster') return;
    // A suspended phone can leave the link up. Keep its session for resumption.
    final cutoff = now() - 3 * o.helloEveryS;
    final peers = [for (final s in sessions.values) if (s.hello != null && s.lastHelloRx > cutoff)
      Cand(s.hello!['eph'], scoreOf(battery: s.hello!['battery'], storeFree: s.hello!['storeFree'], load: s.hello!['load'], contacts: s.hello!['contacts'], stableS: s.hello!['stableS']), s.hello!['role'], s.hello!['battery'])];
    final r = decideRole(self: Cand(eph, selfScore(), role, env['battery']!.round()), peers: peers, current: role, since: roleSince, now: now());
    if (r != role) {
      final before = _wantsForeign();
      role = r; roleSince = now(); stats['roleChanges'] += 1; hooks.onRole?.call(this, r);
      _tr('role', {'role': ['member', 'backup', 'relay'][r]});
      for (final s in sessions.values) { _sendHello(s); if (before != _wantsForeign()) { s.checkSent = false; s.checks = 0; _sendSummary(s, null); } }
    }
  }
}
