// Transport LAN prin TCP: fiecare cadru = len u16 BE | cadru. Același format ca tools/protocol-lab/scenarios/lan-probe.js.
// Un transport BLE trebuie să implementeze aceeași interfață (linkUp/receive/pull/linkDown) — TODO pas următor.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'node.dart';

class TcpLink {
  final MeshNode node; final Socket sock; final String peer; Timer? _pump; final _buf = BytesBuilder(); bool closed = false;
  void Function()? onClose;
  TcpLink(this.node, this.sock, {this.onClose}) : peer = '${sock.remoteAddress.address}:${sock.remotePort}' {
    node.linkUp(peer);
    sock.listen(_onData, onDone: close, onError: (_) => close(), cancelOnError: true);
    _pump = Timer.periodic(const Duration(milliseconds: 20), (_) => _flush());
  }
  void _onData(Uint8List d) {
    _buf.add(d); var b = _buf.takeBytes(); var o = 0;
    while (b.length - o >= 2) {
      final n = (b[o] << 8) | b[o + 1]; if (b.length - o < 2 + n) break;
      node.receive(peer, Uint8List.fromList(b.sublist(o + 2, o + 2 + n))); o += 2 + n;
    }
    if (o < b.length) _buf.add(b.sublist(o));
  }
  void _flush() {
    if (closed) return;
    for (final f in node.pull(peer, 64 * 1024)) { sock.add([(f.length >> 8) & 0xff, f.length & 0xff]); sock.add(f); }
  }
  void close() { if (closed) return; closed = true; _pump?.cancel(); node.linkDown(peer); sock.destroy(); onClose?.call(); }
}

class TcpTransport {
  final MeshNode node; ServerSocket? server; final links = <TcpLink>[]; Timer? _tick;
  TcpTransport(this.node) { _tick = Timer.periodic(const Duration(seconds: 1), (_) => node.tick()); }
  Future<void> listen(int port) async {
    server = await ServerSocket.bind(InternetAddress.anyIPv4, port, shared: true);
    server!.listen((s) => _add(s));
  }
  Future<TcpLink> connect(String host, int port) async => _add(await Socket.connect(host, port, timeout: const Duration(seconds: 5)));
  TcpLink _add(Socket s) { s.setOption(SocketOption.tcpNoDelay, true); late TcpLink l; l = TcpLink(node, s, onClose: () => links.remove(l)); links.add(l); return l; }
  Future<void> close() async { _tick?.cancel(); for (final l in [...links]) { l.close(); } await server?.close(); }
}
