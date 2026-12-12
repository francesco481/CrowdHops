// Starea aplicației Mesh Chat: ca demo-ul Ditto (camera „Public” comună tuturor), dar pe protocolul nostru, peste BLE.
// Identitatea e generată pe telefon și ținută în Keychain/Keystore. Mesh-ul pornește singur.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:mesh_core/mesh_core.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'ble_transport.dart';

const appVersion = '0.4.0';
String b64(List<int> b) => base64Url.encode(b).replaceAll('=', '');
Uint8List unb64(String s) => base64Url.decode(s.padRight((s.length + 3) ~/ 4 * 4, '='));

/// Camera publică, ca „Public” din demo: cheie bine-cunoscută ⇒ oricine are aplicația o poate citi (la fel ca în demo).
/// Releele tot nu pot modifica mesajele (GCM + semnătura expeditorului).
Group publicRoom() => Group(gid: sha256([L('mesh-chat public room v1')]).sublist(0, 16), admin: Uint8List(32), cur: 1,
    epochs: {1: Epoch(sha256([L('mesh-chat public key v1')]), 0)}, open: true);

class ChatMsg {
  final String id, name, text, fromHex; final bool mine; final int created;
  ChatMsg(this.id, this.name, this.text, this.fromHex, this.mine, this.created);
}

class AppState extends ChangeNotifier {
  Identity? me; MeshNode? node; BleTransport? ble; TelemetryLog? log; Directory? dir;
  String? name; String? problem; bool ready = false;
  final names = <String, String>{};            // memberId → nume (din mesaje)
  final linkName = <String, String>{};         // legătură directă → nume (mesaj primit direct de la autor)
  final lastHeard = <String, DateTime>{};      // memberId → ultima dată auzit
  final directMembers = <String>{};
  final sentAt = <String, int>{}; final rcptMs = <int>[];
  int relayed = 0;
  static const _sec = FlutterSecureStorage();
  late String publicGid;

  Future<void> init() async {
    dir = Directory('${(await getApplicationSupportDirectory()).path}/chat')..createSync(recursive: true);
    final p = _prefs(); name = p['name']; names.addAll(Map<String, String>.from(p['names'] ?? {}));
    var sec = await _sec.read(key: 'mesh.identity.v1');
    if (sec == null) { sec = b64(exportIdentitySecret(await newIdentity())); await _sec.write(key: 'mesh.identity.v1', value: sec); }
    me = await identityFromSecret(unb64(sec));
    var lk = await _sec.read(key: 'mesh.localkey.v1');
    if (lk == null) { lk = b64(randomBytes(32)); await _sec.write(key: 'mesh.localkey.v1', value: lk); }
    log = TelemetryLog(Directory('${dir!.path}/telemetry'), session: p['session'] ?? TelemetryLog.newSession(), node: (name ?? 'X').substring(0, 1).toUpperCase());
    final hooks = Hooks()
      ..onTrace = ((e, f) { log?.log(e, f); if (e == 'forward') relayed++; })
      ..onDisplay = ((n, ev) {
        final from = ev['from'] as String;
        if (ev['type'] == 'presence') { names[from] = ev['name']; lastHeard[from] = DateTime.now(); _savePrefs(); notifyListeners(); return; }
        if (ev['type'] != 'msg') return;
        final parsed = split(ev['text']);
        names[from] = parsed.$1; lastHeard[from] = DateTime.now();
        if (ev['direct'] == true && ev['via'] != null) { linkName[ev['via']] = parsed.$1; directMembers.add(from); }
        _savePrefs(); notifyListeners();
      })
      ..onReceipt = ((n, msg, from) { final t = sentAt[msg]; if (t != null) rcptMs.add(DateTime.now().millisecondsSinceEpoch - t); notifyListeners(); });
    node = MeshNode(name: name ?? 'eu', me: me!, backend: FileBackend('${dir!.path}/mesh.log'), localKey: unb64(lk),
        nowFn: () => DateTime.now().millisecondsSinceEpoch / 1000, opts: MeshOptions(mode: 'sync', rcptBatchS: 2), hooks: hooks);
    final pub = publicRoom(); publicGid = pub.gidHex;
    if (!node!.groups.containsKey(publicGid)) node!.joinGroup(pub);
    log!.log('start', {'app_version': appVersion, 'protocol_version': 1, 'mode': 'ble/public'});
    Timer.periodic(const Duration(seconds: 1), (_) => notifyListeners());
    ready = true; notifyListeners();
    if (name != null) await startMesh();
  }

  Map<String, dynamic> _prefs() { final f = File('${dir!.path}/prefs.json'); return f.existsSync() ? jsonDecode(f.readAsStringSync()) : {}; }
  void _savePrefs() => File('${dir!.path}/prefs.json').writeAsStringSync(jsonEncode({'name': name, 'names': names, 'session': log?.session}));

  Future<void> setName(String n) async { name = n.trim().isEmpty ? 'Anonim' : n.trim(); _savePrefs(); notifyListeners(); await startMesh(); }

  Future<void> startMesh() async {
    if (ble?.running == true) return;
    problem = null;
    if (Platform.isAndroid) {
      final st = await [Permission.bluetoothScan, Permission.bluetoothConnect, Permission.bluetoothAdvertise, Permission.locationWhenInUse].request();
      if ([Permission.bluetoothScan, Permission.bluetoothConnect, Permission.bluetoothAdvertise].any((p) => st[p]?.isGranted != true)) {
        problem = 'Permite „Dispozitive din apropiere” în Setări › Aplicații › Mesh Chat › Permisiuni, apoi apasă Reîncearcă.'; notifyListeners(); return;
      }
    }
    ble = BleTransport(node!, log: log)..onLinkUp = _announceSoon;
    try { await ble!.start(); } catch (e) { problem = 'Bluetooth nu a pornit: $e'; ble = null; }
    _announce(); _presenceTimer ??= Timer.periodic(const Duration(seconds: 60), (_) => _announce());
    notifyListeners();
  }

  Timer? _presenceTimer, _soon;
  void _announce() { if (name != null && node != null) node!.sendPresence(publicGid, name!); }
  void _announceSoon() { _soon?.cancel(); _soon = Timer(const Duration(seconds: 2), _announce); }

  Future<void> restartMesh() async { try { await ble?.stop(); } catch (_) {} ble = null; await startMesh(); }

  // ---------- afișare ----------
  /// Telefoane conectate direct, unice: după identitate (din prezență) sau, până o aflăm, după ID-ul efemer.
  /// Cheia unică a telefonului de la capătul unei legături: identitatea (din prezență) sau, până o aflăm, ID-ul efemer.
  /// Două legături cu același ID efemer = același telefon (identitatea aflată pe una se aplică și celeilalte).
  Map<String, String> get _ephToMember => {
        for (final s in node?.sessions.values ?? const <Session>[])
          if (s.memberHex != null && s.hello != null) hex(s.hello!['eph']): s.memberHex!
      };
  String? peerKey(Session s) {
    if (s.hello == null) return null;
    final eph = hex(s.hello!['eph']); final m = s.memberHex ?? _ephToMember[eph];
    return m != null ? 'm:$m' : 'e:$eph';
  }
  Set<String> get directIds => {for (final s in node?.sessions.values ?? const <Session>[]) if (peerKey(s) != null) peerKey(s)!};
  Set<String> get directMemberIds => {for (final k in directIds) if (k.startsWith('m:')) k.substring(2)};
  int get directCount => directIds.length;
  /// Persoane auzite în ultimele 5 minute care NU sunt conectate direct (deci prin releu).
  List<String> get relayedMembers => [for (final e in lastHeard.entries) if (e.key != hex(me!.memberId) && DateTime.now().difference(e.value).inMinutes < 5 && !directMemberIds.contains(e.key)) e.key];
  int get reachableCount => lastHeard.values.where((t) => DateTime.now().difference(t).inMinutes < 10).length;
  bool get ok => problem == null && ble?.state == 'on';
  String get bleLine {
    if (problem != null) return problem!;
    final s = ble?.state;
    if (s == 'off') return 'Bluetooth este oprit — pornește-l.';
    if (s == 'unauthorized') return 'Permite Bluetooth pentru Mesh Chat în Setări.';
    if (s == 'unsupported') return 'Telefonul nu suportă BLE periferic.';
    if (ble == null || s == null || s == 'unknown') return 'Pornesc Bluetooth…';
    if (directCount == 0) return 'Caut telefoane în apropiere…';
    return '$directCount ${directCount == 1 ? 'telefon conectat' : 'telefoane conectate'} prin Bluetooth';
  }

  (String, String) split(String raw) { final i = raw.indexOf('\u001f'); return i < 0 ? ('?', raw) : (raw.substring(0, i), raw.substring(i + 1)); }
  List<ChatMsg> messages() => [
        for (final m in node!.messages().where((m) => m['gid'] == publicGid))
          () { final p = split(m['text'] ?? ''); return ChatMsg(m['id'], p.$1, p.$2, m['from'], m['mine'] == true, m['created']); }()
      ];
  Future<void> send(String text) async {
    final t = text.trim(); if (t.isEmpty) return;
    final id = await node!.sendMessage(publicGid, '${name ?? '?'}\u001f$t');
    sentAt[id] = DateTime.now().millisecondsSinceEpoch; notifyListeners();
  }
  /// 0 = salvat pe telefon · 1 = preluat de un telefon din rețea · 2 = primit (confirmare semnată) de n telefoane
  (int, int) delivery(String id) {
    final st = node!.status(id); final r = (st['receipts'] as List).length;
    if (r > 0) return (2, r);
    if ((st['custody'] as int) > 0) return (1, st['custody'] as int);
    return (0, 0);
  }
  Future<String> exportLog() async {
    final d = Platform.isAndroid ? (await getExternalStorageDirectory())! : await getApplicationDocumentsDirectory();
    return (await log!.export('${d.path}/mesh-${log!.session}-${log!.node}-${log!.boot}.jsonl')).path;
  }
}
