import 'package:flutter/material.dart';
import '../../services/ditto_presence.dart';
import '../theme/crowdhops_theme.dart';

class LeaderStatusSheet extends StatelessWidget {
  const LeaderStatusSheet({super.key, required this.presence});

  final DittoPresence presence;

  @override
  Widget build(BuildContext context) => FractionallySizedBox(
        heightFactor: 0.75,
        child: SafeArea(
          child: ValueListenableBuilder<MeshReading>(
            valueListenable: presence,
            builder: (context, reading, _) {
              final election = reading.election;
              return ListView(padding: const EdgeInsets.all(20), children: [
                const Text('Liderul rețelei',
                    style:
                        TextStyle(fontSize: 21, fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                Text(
                    'Test: ${DittoPresence.leaderTestId.isEmpty ? "neconfigurat" : DittoPresence.leaderTestId}'),
                Text(
                    'Acest telefon: ${DittoPresence.leaderTestLabel.isEmpty ? "fără nume" : DittoPresence.leaderTestLabel}'),
                Text('Ditto: ${reading.phase.name} · '
                    '${reading.peers} dispozitive vizibile'),
                const SizedBox(height: 20),
                Text('Lider: ${election.leader?.label ?? "în așteptare"}',
                    style: const TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                        color: CrowdHopsColors.mint)),
                Text('${election.ranked.length} telefoane conectate în test'),
                const Divider(height: 32),
                Text('Bateria acestui iPhone: ${presence.testBattery}%'),
                const Text('Setează procentul afișat de iOS.'),
                Slider(
                  value: presence.testBattery.toDouble(),
                  min: 0,
                  max: 100,
                  divisions: 100,
                  label: '${presence.testBattery}%',
                  onChanged: (value) => presence.setTestBattery(value.round()),
                ),
                const Divider(height: 32),
                for (final device in election.ranked)
                  Card(
                      child: ListTile(
                    leading: Icon(
                        device.id == election.leader?.id
                            ? Icons.star
                            : Icons.phone_iphone,
                        color: device.id == election.leader?.id
                            ? CrowdHopsColors.mint
                            : null),
                    title: Text(device.label),
                    subtitle: Text('${device.direct} legături directe · '
                        '${device.bridges} perechi depind de el · '
                        '${device.battery}% baterie'),
                    trailing: Text(device.id.length > 6
                        ? device.id.substring(0, 6)
                        : device.id),
                  )),
                const SizedBox(height: 16),
                const Text('Liderul se schimbă când telefoanele apar sau ies '
                    'din rețea. Se alege întâi telefonul care ține conectate '
                    'cele mai multe perechi, apoi după legături directe și '
                    'baterie. Acest test arată legăturile observate, nu '
                    'livrarea mesajelor.'),
              ]);
            },
          ),
        ),
      );
}
