// Mesh Chat — aceeași idee ca demo-ul Ditto (o cameră „Public” comună), dar pe protocolul nostru peste Bluetooth.
// Fără internet, Wi-Fi, router sau server. Toate telefoanele cu aplicația intră automat în aceeași rețea mesh.
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:mesh_core/mesh_core.dart';
import 'app_state.dart';

void main() => runApp(const MeshApp());

class MeshApp extends StatefulWidget {
  const MeshApp({super.key, this.autoInit = true});
  final bool autoInit;
  @override
  State<MeshApp> createState() => _MeshAppState();
}

class _MeshAppState extends State<MeshApp> {
  final s = AppState();
  @override
  void initState() { super.initState(); s.addListener(() { if (mounted) setState(() {}); }); if (widget.autoInit) s.init(); }
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Mesh Chat', debugShowCheckedModeBanner: false,
        theme: ThemeData(colorSchemeSeed: const Color(0xFF0B7A75), useMaterial3: true),
        home: !s.ready ? const Scaffold(body: Center(child: CircularProgressIndicator())) : s.name == null ? NameScreen(s) : ChatScreen(s),
      );
}

class NameScreen extends StatefulWidget {
  const NameScreen(this.s, {super.key}); final AppState s;
  @override
  State<NameScreen> createState() => _NameScreenState();
}
class _NameScreenState extends State<NameScreen> {
  final c = TextEditingController();
  @override
  Widget build(BuildContext context) => Scaffold(body: SafeArea(child: Padding(padding: const EdgeInsets.all(32), child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        const Icon(Icons.hub, size: 72, color: Color(0xFF0B7A75)),
        const SizedBox(height: 16),
        Text('Mesh Chat', style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 8),
        const Text('Mesaje între telefoane apropiate, prin Bluetooth.\nFără internet. Fiecare telefon transmite mai departe pentru ceilalți.', textAlign: TextAlign.center),
        const SizedBox(height: 32),
        TextField(controller: c, maxLength: 20, autofocus: true, decoration: const InputDecoration(labelText: 'Cum te cheamă?', border: OutlineInputBorder()), onSubmitted: (_) => widget.s.setName(c.text)),
        FilledButton(onPressed: () => widget.s.setName(c.text), child: const Text('Intră în chat')),
      ]))));
}

class StatusBanner extends StatelessWidget {
  const StatusBanner(this.s, {super.key}); final AppState s;
  @override
  Widget build(BuildContext context) {
    final color = s.problem != null || s.ble?.state == 'off' || s.ble?.state == 'unauthorized' ? Colors.red.shade700 : s.directCount > 0 ? Colors.green.shade700 : Colors.orange.shade800;
    return Material(color: color, child: InkWell(
      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => NetworkScreen(s))),
      child: Padding(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10), child: Row(children: [
        Icon(s.directCount > 0 ? Icons.bluetooth_connected : Icons.bluetooth_searching, color: Colors.white),
        const SizedBox(width: 10),
        Expanded(child: Text(s.bleLine, style: const TextStyle(color: Colors.white))),
        if (color == Colors.red.shade700) TextButton(onPressed: s.restartMesh, child: const Text('Reîncearcă', style: TextStyle(color: Colors.white)))
        else const Icon(Icons.chevron_right, color: Colors.white),
      ])),
    ));
  }
}

class ChatScreen extends StatefulWidget {
  const ChatScreen(this.s, {super.key}); final AppState s;
  @override
  State<ChatScreen> createState() => _ChatScreenState();
}
class _ChatScreenState extends State<ChatScreen> {
  final c = TextEditingController();
  @override
  Widget build(BuildContext context) {
    final s = widget.s; final msgs = s.messages();
    return Scaffold(
      appBar: AppBar(title: const Text('Public'), actions: [
        IconButton(tooltip: 'Rețea', icon: const Icon(Icons.hub), onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => NetworkScreen(s)))),
      ]),
      body: Column(children: [
        StatusBanner(s),
        Expanded(child: msgs.isEmpty
            ? const Center(child: Padding(padding: EdgeInsets.all(32), child: Text('Niciun mesaj încă.\nScrie ceva — ajunge la toate telefoanele cu Mesh Chat din apropiere, chiar și prin alte telefoane.', textAlign: TextAlign.center)))
            : ListView.builder(reverse: true, padding: const EdgeInsets.all(12), itemCount: msgs.length, itemBuilder: (_, i) => Bubble(s, msgs[msgs.length - 1 - i]))),
        SafeArea(top: false, child: Padding(padding: const EdgeInsets.fromLTRB(12, 4, 8, 8), child: Row(children: [
          Expanded(child: TextField(controller: c, minLines: 1, maxLines: 4, maxLength: 260, textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(hintText: 'Mesaj', counterText: '', border: OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(24))), contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 10)))),
          IconButton.filled(icon: const Icon(Icons.send), onPressed: () async { final t = c.text; c.clear(); await s.send(t); }),
        ]))),
      ]),
    );
  }
}

String hhmm(int unix) { final d = DateTime.fromMillisecondsSinceEpoch(unix * 1000); return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}'; }
Color nameColor(String hexId) => HSLColor.fromAHSL(1, (int.parse(hexId.substring(0, 4), radix: 16) % 360).toDouble(), 0.55, 0.38).toColor();

class Bubble extends StatelessWidget {
  const Bubble(this.s, this.m, {super.key}); final AppState s; final ChatMsg m;
  @override
  Widget build(BuildContext context) {
    final mine = m.mine; final cs = Theme.of(context).colorScheme;
    Widget? tick;
    if (mine) {
      final (lvl, n) = s.delivery(m.id);
      tick = Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(lvl == 0 ? Icons.schedule : lvl == 1 ? Icons.done : Icons.done_all, size: 14, color: lvl == 2 ? Colors.lightBlueAccent : Colors.white70),
        const SizedBox(width: 3),
        Text(lvl == 0 ? 'salvat' : lvl == 1 ? 'în rețea' : 'primit de $n', style: const TextStyle(fontSize: 11, color: Colors.white70)),
      ]);
    }
    return Align(alignment: mine ? Alignment.centerRight : Alignment.centerLeft, child: Container(
      margin: const EdgeInsets.symmetric(vertical: 3), padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
      constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.78),
      decoration: BoxDecoration(color: mine ? cs.primary : cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(16)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (!mine) Text(m.name, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: nameColor(m.fromHex))),
        Text(m.text, style: TextStyle(color: mine ? Colors.white : null, fontSize: 16)),
        const SizedBox(height: 2),
        Row(mainAxisSize: MainAxisSize.min, children: [
          Text(hhmm(m.created), style: TextStyle(fontSize: 11, color: mine ? Colors.white70 : Colors.black45)),
          if (tick != null) ...[const SizedBox(width: 8), tick],
        ]),
      ]),
    ));
  }
}

class NetworkScreen extends StatefulWidget {
  const NetworkScreen(this.s, {super.key}); final AppState s;
  @override
  State<NetworkScreen> createState() => _NetworkScreenState();
}
class _NetworkScreenState extends State<NetworkScreen> {
  @override
  void initState() { super.initState(); widget.s.addListener(_r); }
  @override
  void dispose() { widget.s.removeListener(_r); super.dispose(); }
  void _r() { if (mounted) setState(() {}); }
  @override
  Widget build(BuildContext context) {
    final s = widget.s; final n = s.node!; final b = s.ble;
    final seen = <String>{};
    final direct = [
      for (final e in n.sessions.entries)
        if (s.peerKey(e.value) != null && seen.add(s.peerKey(e.value)!))
          (s.peerKey(e.value)!.startsWith('m:') ? (s.names[s.peerKey(e.value)!.substring(2)] ?? 'telefon') : 'se identifică…', b?.links[e.key]?.rssi)
    ];
    final indirect = [for (final m in s.relayedMembers) s.names[m] ?? '?'];
    final p50 = s.rcptMs.isEmpty ? null : ([...s.rcptMs]..sort())[s.rcptMs.length ~/ 2];
    Widget row(String k, String v) => Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Row(children: [Expanded(child: Text(k)), Text(v, style: const TextStyle(fontWeight: FontWeight.bold))]));
    return Scaffold(
      appBar: AppBar(title: const Text('Rețea')),
      body: ListView(children: [
        StatusBanner(s),
        SizedBox(height: 320, child: CustomPaint(painter: GraphPainter(s.name ?? 'Eu', direct, indirect, Theme.of(context).colorScheme.primary))),
        Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Row(children: const [
          Icon(Icons.circle, size: 10, color: Colors.green), Text(' conectat direct prin Bluetooth   '),
          Icon(Icons.circle, size: 10, color: Colors.grey), Text(' auzit prin alt telefon'),
        ])),
        Padding(padding: const EdgeInsets.all(16), child: Column(children: [
          row('Telefoane conectate direct', '${direct.length}'),
          row('Ajunse prin alt telefon (5 min)', '${indirect.length}'),
          row('Mesaje transmise mai departe pentru alții', '${s.relayed}'),
          row('Timp până la confirmare (median)', p50 == null ? '—' : '$p50 ms'),
          row('Trafic trimis / primit', '${_kb(n.stats['txBytes'])} / ${_kb(n.stats['rxBytes'])}'),
          row('Mesaje stocate pe telefon', '${n.store.events.length}'),
          if (b?.lastError != null) row('Ultima eroare Bluetooth', b!.lastError!),
          const SizedBox(height: 12),
          OutlinedButton.icon(icon: const Icon(Icons.download), label: const Text('Exportă jurnalul de măsurători'), onPressed: () async {
            final p = await s.exportLog(); if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Salvat: ${p.split('/').last}')));
          }),
        ])),
      ]),
    );
  }
  String _kb(dynamic v) => '${((v as int) / 1024).toStringAsFixed(1)} KB';
}

class GraphPainter extends CustomPainter {
  GraphPainter(this.me, this.direct, this.indirect, this.color);
  final String me; final List<(String, int?)> direct; final List<String> indirect; final Color color;
  @override
  void paint(Canvas c, Size size) {
    final ctr = Offset(size.width / 2, size.height / 2); final r1 = size.shortestSide * 0.27, r2 = size.shortestSide * 0.44;
    final pts = <Offset>[];
    for (var i = 0; i < direct.length; i++) { final a = -math.pi / 2 + 2 * math.pi * i / math.max(1, direct.length); pts.add(ctr + Offset(math.cos(a), math.sin(a)) * r1); }
    for (final p in pts) { c.drawLine(ctr, p, Paint()..color = Colors.green..strokeWidth = 3); }
    for (var i = 0; i < indirect.length; i++) {
      final a = -math.pi / 2 + math.pi / math.max(1, indirect.length) + 2 * math.pi * i / math.max(1, indirect.length);
      final p = ctr + Offset(math.cos(a), math.sin(a)) * r2;
      final from = pts.isEmpty ? ctr : pts.reduce((x, y) => (x - p).distance < (y - p).distance ? x : y);
      _dash(c, from, p); _node(c, p, indirect[i], Colors.grey, null);
    }
    for (var i = 0; i < direct.length; i++) { _node(c, pts[i], direct[i].$1, Colors.green, direct[i].$2); }
    _node(c, ctr, me, color, null, big: true);
  }
  void _dash(Canvas c, Offset a, Offset b) {
    final p = Paint()..color = Colors.grey..strokeWidth = 2; final d = b - a; final n = (d.distance / 8).floor();
    for (var i = 0; i < n; i += 2) { c.drawLine(a + d * (i / n), a + d * ((i + 1) / n), p); }
  }
  void _node(Canvas c, Offset p, String label, Color col, int? rssi, {bool big = false}) {
    c.drawCircle(p, big ? 30 : 22, Paint()..color = col);
    final tp = TextPainter(text: TextSpan(text: label.isEmpty ? '?' : label.characters.first.toUpperCase(), style: TextStyle(color: Colors.white, fontSize: big ? 22 : 16, fontWeight: FontWeight.bold)), textDirection: TextDirection.ltr)..layout();
    tp.paint(c, p - Offset(tp.width / 2, tp.height / 2));
    final lp = TextPainter(text: TextSpan(text: rssi == null ? label : '$label\n$rssi dBm', style: const TextStyle(color: Colors.black87, fontSize: 12)), textAlign: TextAlign.center, textDirection: TextDirection.ltr)..layout(maxWidth: 110);
    lp.paint(c, p + Offset(-lp.width / 2, big ? 34 : 26));
  }
  @override
  bool shouldRepaint(covariant CustomPainter _) => true;
}
