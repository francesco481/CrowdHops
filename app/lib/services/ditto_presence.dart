import 'dart:async';

import 'package:ditto_live/ditto_live.dart' as sdk;
import 'package:flutter/foundation.dart';
import '../domain/leader_election.dart';

enum MeshPhase { setup, starting, authError, failed, ready }

typedef MeshReading = ({MeshPhase phase, int peers, LeaderElection election});

/// Only observes presence. No chat, location or SOS documents are published.
class DittoPresence extends ValueNotifier<MeshReading> {
  DittoPresence()
      : super((
          phase: MeshPhase.setup,
          peers: 0,
          election: const LeaderElection(null, [])
        ));

  static const _id = String.fromEnvironment('DITTO_DATABASE_ID');
  static const _token = String.fromEnvironment('DITTO_DEVELOPMENT_TOKEN');
  static const _url = String.fromEnvironment('DITTO_SERVER_URL');
  static const leaderTestId = String.fromEnvironment('LEADER_TEST_ID');
  static const leaderTestLabel = String.fromEnvironment('LEADER_TEST_LABEL');

  sdk.Ditto? _client;
  sdk.PresenceObserver? _observer;
  bool _disposed = false;
  bool _authFailed = false;
  int _testBattery = 50;

  int get testBattery => _testBattery;

  void setTestBattery(int percent) {
    _testBattery = percent.clamp(0, 100);
    final client = _client;
    if (client == null || _observer == null) {
      _report(value.phase, value.peers);
      return;
    }
    client.presence.peerMetadata = {
      ...client.presence.peerMetadata,
      'crowdhopsLeaderTest': leaderTestId,
      'label': leaderTestLabel,
      'battery': _testBattery,
    };
    _refresh(client.presence.graph);
  }

  void _report(MeshPhase phase, [int peers = 0]) {
    if (!_disposed) {
      value = (
        phase: phase,
        peers: peers,
        election: const LeaderElection(null, [])
      );
    }
  }

  void _refresh(sdk.PresenceGraph graph) {
    if (_authFailed || _disposed) return;
    final devices = <LeaderCandidate>[];
    final known = <String>{};
    for (final peer in [graph.localPeer, ...graph.remotePeers]) {
      if (peer.peerKey.isEmpty || !known.add(peer.peerKey)) {
        continue;
      }
      final metadata =
          peer.peerKey == graph.localPeer.peerKey && leaderTestId.isNotEmpty
              ? {
                  ...peer.peerMetadata,
                  'crowdhopsLeaderTest': leaderTestId,
                  'label': leaderTestLabel,
                  'battery': _testBattery
                }
              : peer.peerMetadata;
      if (leaderTestId.isEmpty ||
          metadata['crowdhopsLeaderTest'] != leaderTestId) {
        continue;
      }
      final battery = metadata['battery'];
      if (battery is! num || battery < 0 || battery > 100) {
        continue;
      }
      final label = metadata['label'];
      devices.add(LeaderCandidate(
          peer.peerKey,
          label is String && label.isNotEmpty ? label : peer.deviceName,
          battery.toInt()));
    }
    final ids = devices.map((d) => d.id).toSet();
    final links = <(String, String)>[];
    final seen = <String>{};
    for (final peer in [graph.localPeer, ...graph.remotePeers]) {
      for (final connection in peer.connections) {
        final a = connection.peer1;
        final b = connection.peer2;
        if (!ids.contains(a) || !ids.contains(b)) continue;
        final pair = [a, b]..sort();
        if (seen.add('${pair[0]}:${pair[1]}')) links.add((a, b));
      }
    }
    final localId = graph.localPeer.peerKey;
    final component = <String>{if (ids.contains(localId)) localId};
    final queue = component.toList();
    for (var index = 0; index < queue.length; index++) {
      final current = queue[index];
      for (final (a, b) in links) {
        final next = a == current
            ? b
            : b == current
                ? a
                : null;
        if (next != null && component.add(next)) queue.add(next);
      }
    }
    value = (
      phase: MeshPhase.ready,
      peers: graph.remotePeers.length,
      election: electLeader(
          devices.where((d) => component.contains(d.id)).toList(),
          links
              .where((edge) =>
                  component.contains(edge.$1) && component.contains(edge.$2))
              .toList())
    );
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
    if (kIsWeb ||
        _id.isEmpty ||
        _token.isEmpty ||
        leaderTestId.isEmpty ||
        !_url.startsWith('https://')) {
      return;
    }
    _report(MeshPhase.starting);
    try {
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
      if (leaderTestId.isNotEmpty) {
        client.presence.peerMetadata = {
          ...client.presence.peerMetadata,
          'crowdhopsLeaderTest': leaderTestId,
          'label': leaderTestLabel,
          'battery': _testBattery,
        };
      }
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
