import 'dart:async';

import 'package:crowdhops/backend/transport/mesh_v1_transport.dart';
import 'package:mesh_core/mesh_core.dart' as core;

/// Joins mesh v1 protocol cores in memory, link by link, in place of BLE.
/// Frames travel only over links, so a phone two links away gets a packet
/// only because the phone in between carries it.
class MemoryAir {
  final List<MemoryPhone> phones = [];
  final Set<String> _links = {};
  Timer? _pump, _tick;

  MemoryPhone addPhone(String name) {
    final phone = MemoryPhone._(this, name);
    phones.add(phone);
    return phone;
  }

  static String _key(MemoryPhone a, MemoryPhone b) =>
      a.name.compareTo(b.name) < 0 ? '${a.name}|${b.name}' : '${b.name}|${a.name}';

  bool linked(MemoryPhone a, MemoryPhone b) => _links.contains(_key(a, b));

  void link(MemoryPhone a, MemoryPhone b) {
    if (!_links.add(_key(a, b))) return;
    a.node?.linkUp(b.name, mtu: 180);
    b.node?.linkUp(a.name, mtu: 180);
    _run();
  }

  void unlink(MemoryPhone a, MemoryPhone b) {
    if (!_links.remove(_key(a, b))) return;
    a.node?.linkDown(b.name);
    b.node?.linkDown(a.name);
  }

  void _run() {
    _pump ??= Timer.periodic(const Duration(milliseconds: 5), (_) {
      for (final from in phones) {
        final node = from.node;
        if (node == null) continue;
        for (final to in phones) {
          if (identical(from, to) || !linked(from, to) || to.node == null) continue;
          for (final frame in node.pull(to.name, 180 * 8)) {
            to.node!.receive(from.name, frame);
          }
        }
      }
    });
    _tick ??= Timer.periodic(const Duration(milliseconds: 100), (_) {
      for (final phone in phones) {
        phone.node?.tick();
      }
    });
  }

  void dispose() {
    _pump?.cancel();
    _tick?.cancel();
  }
}

class MemoryPhone extends MeshV1Links {
  MemoryPhone._(this.air, this.name);

  final MemoryAir air;
  final String name;
  core.MeshNode? node;

  /// What the phone's Bluetooth reports; `off` until someone turns it on.
  String radio = 'on';
  int starts = 0;

  @override
  String get radioState => radio;

  /// Everything this phone's protocol core holds, as one byte list.
  List<int> get allBytes => [
        for (final e in node?.store.events.values ?? const <core.StoredEvent>[])
          ...e.env.raw,
      ];

  int get storedEvents => node?.store.events.length ?? 0;

  // What a phone keeps on disk across a restart of the app.
  core.Identity? _identity;
  core.MemBackend? _journal;

  bool _unnoticed = false;

  /// The app was closed: its links end, as when a real radio goes quiet. Its
  /// identity and journal stay for the next [open]. With [unnoticed] the
  /// radio link itself stays up, so the other phones keep their old session
  /// and are told nothing when the app comes back.
  void powerOff({bool unnoticed = false}) {
    _unnoticed = unnoticed;
    if (!unnoticed) {
      for (final other in air.phones) {
        if (!identical(other, this) && air.linked(this, other)) {
          other.node?.linkDown(name);
        }
      }
    }
    node = null;
  }

  Future<core.MeshNode> open(core.Hooks hooks) async {
    final journal = _journal;
    final opened = core.MeshNode(
      name: name,
      me: _identity ??= await core.newIdentity(),
      backend: journal == null ? (_journal = core.MemBackend()) : journal.reopen(),
      nowFn: () => DateTime.now().millisecondsSinceEpoch / 1000,
      opts: core.MeshOptions(mode: 'sync', maxNewPerMinPerPeer: 3000),
      hooks: hooks,
    );
    node = opened;
    return opened;
  }

  @override
  Future<void> start() async {
    starts++;
    // Links made before this phone's core existed.
    for (final other in air.phones) {
      if (!identical(other, this) && air.linked(this, other)) {
        node?.linkUp(other.name, mtu: 180);
        if (!_unnoticed) other.node?.linkUp(name, mtu: 180);
      }
    }
    _unnoticed = false;
    air._run();
  }

  @override
  Future<void> stop() async {}

  @override
  int get uniquePeers => {
        for (final other in air.phones)
          if (!identical(other, this) &&
              air.linked(this, other) &&
              node?.sessions[other.name]?.hello != null)
            other.name,
      }.length;

  MeshV1Transport transport({
    Future<bool> Function()? askPermissions,
    Future<bool> Function()? hasPermissions,
  }) =>
      MeshV1Transport(
        openNode: open,
        links: (_) => this,
        askPermissions: askPermissions,
        hasPermissions: hasPermissions,
        positionGap: const Duration(milliseconds: 20),
        beaconGap: const Duration(milliseconds: 60),
        pollEvery: const Duration(milliseconds: 40),
        retryEvery: const Duration(milliseconds: 120),
      );
}
