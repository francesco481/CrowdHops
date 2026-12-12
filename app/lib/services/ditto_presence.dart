import 'dart:async';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:ditto_live/ditto_live.dart' as sdk;
import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';

enum MeshPhase { setup, starting, permissions, authError, failed, ready }

typedef MeshReading = ({MeshPhase phase, int peers});

/// Only observes presence. No chat, location or SOS documents are published.
class DittoPresence extends ValueNotifier<MeshReading> {
  DittoPresence() : super((phase: MeshPhase.setup, peers: 0));

  static const _id = String.fromEnvironment('DITTO_DATABASE_ID');
  static const _token = String.fromEnvironment('DITTO_DEVELOPMENT_TOKEN');
  static const _url = String.fromEnvironment('DITTO_SERVER_URL');

  sdk.Ditto? _client;
  sdk.PresenceObserver? _observer;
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
      if (api >= 33) Permission.nearbyWifiDevices else Permission.locationWhenInUse,
    ];
    final result = await permissions.request();
    return permissions.every((p) => result[p]?.isGranted == true);
  }

  void _report(MeshPhase phase, [int peers = 0]) {
    if (!_disposed) value = (phase: phase, peers: peers);
  }

  void _refresh(sdk.PresenceGraph graph) {
    if (!_authFailed) _report(MeshPhase.ready, graph.remotePeers.length);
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
    if (kIsWeb || _id.isEmpty || _token.isEmpty || !_url.startsWith('https://')) {
      return;
    }
    _report(MeshPhase.starting);
    try {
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
      await client.auth.setExpirationHandler(_login);
      if (_disposed) return;
      // Keep online authentication but exclude server sync, as in DittoChat.
      client.updateTransportConfig((config) {
        config.connect.webSocketUrls = {};
      });
      client.sync.start();
      _observer = client.presence.observe(_refresh);
      _refresh(client.presence.graph);
    } catch (error) {
      debugPrint('Ditto startup failed (${error.runtimeType})');
      _report(MeshPhase.failed);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _observer?.stop();
    final client = _client;
    if (client != null) unawaited(client.close());
    super.dispose();
  }
}
