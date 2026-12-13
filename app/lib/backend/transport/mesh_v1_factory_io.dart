import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:mesh_core/mesh_core.dart' as core;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import 'gnss_source.dart';
import 'mesh_transport.dart';
import 'mesh_v1_ble.dart';
import 'mesh_v1_transport.dart';

/// The mesh v1 transport on a phone: protocol core with its log in the app's
/// support folder, identity and local key in the Keychain / Keystore, native
/// BLE links.
MeshTransport? createMeshV1Transport() => MeshV1Transport(
      openNode: _openNode,
      links: MeshV1BleLinks.new,
      askPermissions: _askPermissions,
      hasPermissions: _hasPermissions,
      gnss: NativeGnssSource(),
    );

const _secure = FlutterSecureStorage();

Future<Uint8List> _secret(String key, Future<Uint8List> Function() create) async {
  final saved = await _secure.read(key: key);
  if (saved != null) {
    try {
      return base64Decode(saved);
    } on FormatException {
      // unreadable: replaced below
    }
  }
  final fresh = await create();
  await _secure.write(key: key, value: base64Encode(fresh));
  return fresh;
}

Future<core.MeshNode> _openNode(core.Hooks hooks) async {
  final dir = Directory('${(await getApplicationSupportDirectory()).path}/meshv1')
    ..createSync(recursive: true);
  // The protocol's own identity, used only for the carrier envelope. The
  // identity friends know (the QR code) is the app's and lives above it.
  final identity = await core.identityFromSecret(await _secret(
    'crowdhops.meshv1.identity',
    () async => core.exportIdentitySecret(await core.newIdentity()),
  ));
  final localKey = await _secret(
    'crowdhops.meshv1.localkey',
    () async => core.randomBytes(32),
  );
  return core.MeshNode(
    name: 'crowdhops',
    me: identity,
    backend: core.FileBackend('${dir.path}/mesh.log'),
    localKey: localKey,
    nowFn: () => DateTime.now().millisecondsSinceEpoch / 1000,
    // `sync`: every phone carries every packet.
    // The limit of new events per neighbour is raised from 240 a minute: a
    // neighbour relays every phone's position, about one a second each.
    // HELLO every 5 s (37 bytes): it is what tells a live link from one whose
    // other end is gone (see MeshV1BleLinks.quietLimit).
    opts: core.MeshOptions(mode: 'sync', maxNewPerMinPerPeer: 3000, helloEveryS: 5),
    hooks: hooks,
  );
}

const _radioPermissions = [
  Permission.bluetoothScan,
  Permission.bluetoothConnect,
  Permission.bluetoothAdvertise,
];

/// Without a dialog: for trying again after the user was already asked.
Future<bool> _hasPermissions() async {
  if (defaultTargetPlatform != TargetPlatform.android) return true;
  for (final permission in _radioPermissions) {
    if (!await permission.isGranted) return false;
  }
  return true;
}

Future<bool> _askPermissions() async {
  if (defaultTargetPlatform != TargetPlatform.android) return true;
  // Location is for the phone's own GPS position; the mesh works without it.
  final result =
      await [..._radioPermissions, Permission.locationWhenInUse].request();
  return _radioPermissions.every((p) => result[p]?.isGranted == true);
}
