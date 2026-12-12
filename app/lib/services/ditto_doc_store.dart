import 'dart:convert';

import 'package:ditto_live/ditto_live.dart' as sdk;
import 'package:flutter/foundation.dart';

import '../backend/transport/ditto_mesh_transport.dart';

/// [MeshDocStore] on a running Ditto client.
///
/// A document is `{_id, p: base64 bytes, t: unix seconds}`. The subscription
/// has no group filter on purpose: a phone only passes on documents it
/// subscribes to, so every phone must hold every document for the mesh to
/// relay between strangers. Privacy comes from the encryption above.
class DittoDocStore implements MeshDocStore {
  DittoDocStore(this.ditto);

  final sdk.Ditto ditto;

  @override
  Future<void> put(String collection, MeshDoc doc, {required bool replace}) async {
    final onConflict = replace ? 'UPDATE' : 'NOTHING';
    await ditto.store.execute(
      'INSERT INTO $collection DOCUMENTS (:doc) ON ID CONFLICT DO $onConflict',
      arguments: {
        'doc': {'_id': doc.id, 'p': base64Encode(doc.bytes), 't': doc.unixSec},
      },
    );
  }

  @override
  void Function() watch(
    String collection,
    int sinceSec,
    void Function(List<MeshDoc> docs) onDocs,
  ) {
    final query = 'SELECT * FROM $collection WHERE t > :since';
    final arguments = {'since': sinceSec};
    final subscription =
        ditto.sync.registerSubscription(query, arguments: arguments);
    final observer = ditto.store.registerObserver(
      query,
      arguments: arguments,
      onChange: (result) {
        final docs = <MeshDoc>[];
        for (final item in result.items) {
          final doc = _decode(item.value);
          if (doc != null) docs.add(doc);
        }
        onDocs(docs);
      },
    );
    return () {
      try {
        observer.cancel();
        subscription.cancel();
      } catch (error) {
        debugPrint('CrowdHops: mesh store unwatch failed (${error.runtimeType})');
      }
    };
  }

  /// Documents come from other phones; a malformed one is skipped.
  static MeshDoc? _decode(Map<String, dynamic> value) {
    final id = value['_id'];
    final payload = value['p'];
    final time = value['t'];
    if (id is! String || payload is! String || time is! num) return null;
    try {
      return MeshDoc(
        id: id,
        bytes: base64Decode(payload),
        unixSec: time.toInt(),
      );
    } on FormatException {
      return null;
    }
  }
}
