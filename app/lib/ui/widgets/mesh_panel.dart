import 'package:ditto_live/ditto_live.dart' as sdk;
import 'package:flutter/material.dart';
import '../../domain/l10n.dart';
import '../../services/ditto_presence.dart';

class MeshPanel extends StatelessWidget {
  const MeshPanel(this.service, this.l10n, {super.key});
  final DittoPresence service;
  final L10n l10n;

  String _name(sdk.Peer p) {
    final key = p.peerKey;
    final suffix = key.length >= 6 ? ' · ${key.substring(key.length - 6)}' : '';
    return '${p.deviceName.isEmpty ? (p.os ?? "Ditto") : p.deviceName}$suffix';
  }

  String _link(sdk.Peer local, sdk.Peer remote) {
    final links = {
      for (final c in local.connections)
        if (remote.peerKey.isNotEmpty &&
            ((c.peer1 == local.peerKey && c.peer2 == remote.peerKey) ||
                (c.peer2 == local.peerKey && c.peer1 == remote.peerKey)))
          switch (c.connectionType) {
            sdk.ConnectionType.bluetooth => 'Bluetooth LE',
            sdk.ConnectionType.accessPoint => 'LAN',
            sdk.ConnectionType.p2pWifi => 'Wi-Fi P2P',
            _ => c.connectionType.name,
          },
    };
    return links.isEmpty
        ? l10n.t('Fără legătură directă raportată', 'No direct link reported')
        : links.join(' + ');
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: service,
        builder: (context, _) {
          final graph = service.graph;
          final t = l10n.t;
          final phase = service.value.phase;
          return FractionallySizedBox(
            heightFactor: .78,
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Row(children: [
                  Expanded(
                      child: Text('Mesh · ${service.value.peers}',
                          style: Theme.of(context).textTheme.titleLarge)),
                  const CloseButton(),
                ]),
                if (graph != null) ...[
                  ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.smartphone),
                      title: Text(_name(graph.localPeer)),
                      subtitle: Text(t('Acest telefon', 'This phone'))),
                  for (final p in graph.remotePeers)
                    ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.devices),
                        title: Text(_name(p)),
                        subtitle: Text([
                          if (p.os != null) p.os!,
                          _link(graph.localPeer, p)
                        ].join(' · '))),
                  if (graph.remotePeers.isEmpty)
                    Text(t('Niciun alt telefon vizibil.',
                        'No other phones visible.')),
                ],
                const Divider(height: 32),
                Text('Ditto · ${phase.name}'),
                Text(
                    '${t("Autentificare", "Login")} · ${switch (service.authenticated) {
                  true => "OK",
                  false => t("neconfirmată", "unconfirmed"),
                  null => "—",
                }}'),
                for (final p in service.missing)
                  Text('${t("Lipsește", "Missing")} · ${p.split(".").last}'),
                for (final e in service.conditions.entries)
                  Text('${e.key} · ${e.value}'),
                if (service.conditions.isEmpty)
                  Text(t('Niciun eveniment de transport raportat.',
                      'No transport events reported.')),
                const SizedBox(height: 18),
                OutlinedButton.icon(
                  onPressed:
                      phase == MeshPhase.starting || phase == MeshPhase.setup
                          ? null
                          : service.start,
                  icon: const Icon(Icons.refresh),
                  label: Text(t('Repornește conexiunea', 'Restart connection')),
                ),
              ],
            ),
          );
        },
      );
}
