
import 'package:crowdhops/backend/transport/ditto_mesh_transport.dart';
import 'package:flutter/foundation.dart';

/// Stands in for Ditto in tests: every phone keeps its own copy of the
/// documents and copies travel only over links, hop by hop. A phone that is
/// two links away gets a document only because the phone in between holds it.
class FakeMesh {
  final List<FakePhone> phones = [];

  FakePhone addPhone(String name) {
    final phone = FakePhone._(this, name);
    phones.add(phone);
    return phone;
  }

  void link(FakePhone a, FakePhone b) {
    a._links.add(b);
    b._links.add(a);
    a._offerAllTo(b);
    b._offerAllTo(a);
    a._peersChanged();
    b._peersChanged();
  }

  void unlink(FakePhone a, FakePhone b) {
    a._links.remove(b);
    b._links.remove(a);
    a._peersChanged();
    b._peersChanged();
  }
}

class _Stored {
  final MeshDoc doc;
  final int version;
  const _Stored(this.doc, this.version);
}

class _Watch {
  final String collection;
  final int sinceSec;
  final void Function(List<MeshDoc>) onDocs;
  const _Watch(this.collection, this.sinceSec, this.onDocs);
}

class FakePhone extends ChangeNotifier implements MeshDocStore {
  FakePhone._(this.mesh, this.name);

  final FakeMesh mesh;
  final String name;
  final Set<FakePhone> _links = {};
  final Map<String, Map<String, _Stored>> _data = {};
  final List<_Watch> _watches = [];

  /// False while "Ditto" is not running on this phone.
  bool online = true;

  MeshDocStore? get store => online ? this : null;

  /// Like Ditto's presence graph: every phone reachable over links.
  int get peers {
    final seen = <FakePhone>{this};
    final queue = [this];
    while (queue.isNotEmpty) {
      for (final next in queue.removeLast()._links) {
        if (seen.add(next)) queue.add(next);
      }
    }
    return seen.length - 1;
  }

  void setOnline(bool value) {
    online = value;
    notifyListeners();
  }

  void _peersChanged() {
    for (final phone in mesh.phones) {
      phone.notifyListeners();
    }
  }

  List<MeshDoc> docs(String collection) =>
      (_data[collection]?.values ?? const <_Stored>[]).map((s) => s.doc).toList();

  /// Everything this phone holds, as one byte list: what its owner could read.
  Uint8List get allBytes => Uint8List.fromList([
        for (final collection in _data.values)
          for (final stored in collection.values) ...stored.doc.bytes,
      ]);

  @override
  Future<void> put(String collection, MeshDoc doc, {required bool replace}) async {
    final existing = _data[collection]?[doc.id];
    if (existing != null && !replace) return;
    _accept(collection, _Stored(doc, (existing?.version ?? 0) + 1));
  }

  /// Writes a document as another app version or a hostile phone could.
  void inject(String collection, MeshDoc doc) =>
      _accept(collection, _Stored(doc, (_data[collection]?[doc.id]?.version ?? 0) + 1));

  void _accept(String collection, _Stored incoming) {
    final docs = _data.putIfAbsent(collection, () => {});
    final existing = docs[incoming.doc.id];
    if (existing != null && existing.version >= incoming.version) return;
    docs[incoming.doc.id] = incoming;
    for (final watch in List.of(_watches)) {
      if (watch.collection == collection) _notify(watch);
    }
    for (final peer in List.of(_links)) {
      peer._accept(collection, incoming);
    }
  }

  void _offerAllTo(FakePhone peer) {
    for (final entry in _data.entries) {
      for (final stored in List.of(entry.value.values)) {
        peer._accept(entry.key, stored);
      }
    }
  }

  void _notify(_Watch watch) {
    watch.onDocs([
      for (final stored in _data[watch.collection]?.values ?? const <_Stored>[])
        if (stored.doc.unixSec > watch.sinceSec) stored.doc,
    ]);
  }

  @override
  void Function() watch(
    String collection,
    int sinceSec,
    void Function(List<MeshDoc> docs) onDocs,
  ) {
    final watch = _Watch(collection, sinceSec, onDocs);
    _watches.add(watch);
    _notify(watch);
    return () => _watches.remove(watch);
  }

  DittoMeshTransport transport({
    Duration beaconInterval = const Duration(milliseconds: 40),
  }) =>
      DittoMeshTransport(
        changes: this,
        currentStore: () => store,
        currentPeers: () => peers,
        beaconInterval: beaconInterval,
      );
}
