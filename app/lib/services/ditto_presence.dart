import 'dart:async';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:ditto_live/ditto_live.dart' as sdk;
import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';

import '../backend/transport/ditto_mesh_transport.dart';
import 'ditto_doc_store.dart';

enum MeshPhase { setup, starting, permissions, authError, failed, ready }

typedef MeshReading = ({MeshPhase phase, int peers});

/// Owns the Ditto client: permissions, login, sync and the presence graph.
/// Packets and beacons go through [docStore], used by `DittoMeshTransport`.
class DittoPresence extends ValueNotifier<MeshReading> {
  DittoPresence() : super((phase: MeshPhase.setup, peers: 0));

  static const _id = String.fromEnvironment('DITTO_DATABASE_ID');
  static const _token = String.fromEnvironment('DITTO_DEVELOPMENT_TOKEN');
  static const _url = String.fromEnvironment('DITTO_SERVER_URL');

  /// True when the build carries the Ditto settings (`--dart-define-from-file`).
  /// Without them the app falls back to its own radio transport.
  static bool get isConfigured =>
      !kIsWeb && _id.isNotEmpty && _token.isNotEmpty && _url.startsWith('https://');

  sdk.Ditto? _client;
  DittoDocStore? _docStore;

  /// The synced store of the running client, or null while Ditto is down.
  MeshDocStore? get docStore {
    final client = _client;
    if (client == null) return null;
    final cached = _docStore;
    if (cached != null && identical(cached.ditto, client)) return cached;
    return _docStore = DittoDocStore(client);
  }
  sdk.PresenceObserver? _observer;
  sdk.TransportConditionsObserver? _conditions;
  final conditions = <String, String>{};
  sdk.PresenceGraph? graph;
  List<String> missing = [];
  bool? get authenticated => _client?.auth.status.isAuthenticated;
  bool _busy = false;
  bool _disposed = false;
  bool _authFailed = false;

  Future<bool> _androidPermissions() async {
    final api = (await DeviceInfoPlugin().androidInfo).version.sdkInt;
    final permissions = [
      if (api >= 31) ...[
        Permission.bluetoothScan,
        Permission.bluetoothAdvertise,
        Permission.bluetoothConnect,
      ],
      if (api >= 33)
        Permission.nearbyWifiDevices
      else
        Permission.locationWhenInUse,
    ];
    // Location is asked in the same dialog round for the user's own GPS
    // position. The mesh works without it, so it is not required below.
    final result =
        await [...permissions, Permission.locationWhenInUse].request();
    missing = await sdk.DittoSyncPermissions().missingPermissions();
    return missing.isEmpty &&
        permissions.every((p) => result[p]?.isGranted == true);
  }

  void _report(MeshPhase phase, [int peers = 0]) {
    if (_disposed) return;
    final next = (phase: phase, peers: peers);
    if (value == next) {
      notifyListeners();
    } else {
      value = next;
    }
  }

  void _refresh(sdk.PresenceGraph graph) {
    this.graph = graph;
    _report(_authFailed ? MeshPhase.authError : MeshPhase.ready,
        graph.remotePeers.length);
  }

  Future<void> _login(sdk.Ditto client, Duration remaining) async {
    try {
      await client.auth.login(
        token: _token,
        provider: sdk.Authenticator.developmentProvider,
      );
      if (_disposed || client != _client) return;
      _authFailed = false;
      if (_observer != null) _refresh(client.presence.graph);
    } catch (_) {
      if (_disposed || client != _client) return;
      _authFailed = true;
      _report(MeshPhase.authError);
    }
  }

  Future<void> start() async {
    if (!isConfigured) return;
    if (_busy || _disposed) return;
    _busy = true;
    try {
      final old = _client;
      _client = null;
      _observer?.stop();
      _observer = null;
      _conditions?.stop();
      _conditions = null;
      conditions.clear();
      graph = null;
      missing = [];
      _authFailed = false;
      _report(MeshPhase.starting);
      if (old != null) await old.close();
      if (_disposed) return;
      if (defaultTargetPlatform == TargetPlatform.android &&
          !await _androidPermissions()) {
        _report(MeshPhase.permissions);
        return;
      }
      if (_disposed) return;
      final client = await sdk.Ditto.open(sdk.DittoConfig(
        databaseID: _id,
        connect: const sdk.DittoConfigConnectServer(url: _url),
      ));
      if (_disposed) {
        await client.close();
        return;
      }
      _client = client;
      _conditions = client.observeTransportConditions((event) {
        if (_disposed || _client != client) return;
        conditions[event.source.name] = event.condition.name;
        notifyListeners();
      });
      await client.auth.setExpirationHandler(_login);
      if (_disposed) return;
      // Keep online authentication but exclude server sync, as in DittoChat.
      client.updateTransportConfig((config) {
        config.connect.webSocketUrls = {};
        config.peerToPeer.bluetoothLE.isEnabled = true;
        config.peerToPeer.lan.isEnabled = true;
        config.peerToPeer.lan.isMdnsEnabled = true;
      });
      client.sync.start();
      _observer = client.presence.observe(_refresh);
      _refresh(client.presence.graph);
    } catch (error) {
      debugPrint('Ditto startup failed (${error.runtimeType})');
      _report(MeshPhase.failed);
    } finally {
      _busy = false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _conditions?.stop();
    _observer?.stop();
    final client = _client;
    if (client != null) unawaited(client.close());
    super.dispose();
  }
}
