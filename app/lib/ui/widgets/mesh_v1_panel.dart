import 'package:flutter/material.dart';

import '../../backend/transport/mesh_v1_status.dart';
import '../../domain/l10n.dart';
import '../theme/crowdhops_theme.dart';

/// The mesh v1 transport's short state, for the top bar.
String meshV1Label(MeshV1Status s, L10n l10n) => switch (s.phase) {
      MeshV1Phase.idle || MeshV1Phase.starting => 'Mesh v1 · ${l10n.t("pornește", "starting")}…',
      MeshV1Phase.noPermission => l10n.t('Mesh v1 · fără permisiuni', 'Mesh v1 · no permission'),
      MeshV1Phase.bluetoothOff => l10n.t('Mesh v1 · Bluetooth oprit', 'Mesh v1 · Bluetooth off'),
      MeshV1Phase.unauthorized => l10n.t('Mesh v1 · Bluetooth nepermis', 'Mesh v1 · Bluetooth not allowed'),
      MeshV1Phase.unsupported => l10n.t('Mesh v1 · fără BLE', 'Mesh v1 · no BLE'),
      MeshV1Phase.failed => l10n.t('Mesh v1 · eroare', 'Mesh v1 · error'),
      MeshV1Phase.searching => s.links > 0
          ? l10n.t('Mesh v1 · se conectează', 'Mesh v1 · connecting')
          : l10n.t('Mesh v1 · caută telefoane', 'Mesh v1 · searching'),
      MeshV1Phase.connected => 'Mesh v1 · ${s.peers} ${l10n.t("în jur", "nearby")}',
    };

/// What to do about the current state, in one sentence.
String _advice(MeshV1Status s, L10n l10n) => switch (s.phase) {
      MeshV1Phase.noPermission => l10n.t(
          'Permite „Dispozitive din apropiere” (Bluetooth) pentru CrowdHops în Setări. Aplicația reîncearcă singură.',
          'Allow Nearby devices (Bluetooth) for CrowdHops in Settings. The app retries by itself.'),
      MeshV1Phase.bluetoothOff => l10n.t(
          'Pornește Bluetooth. Aplicația reîncearcă singură în câteva secunde.',
          'Turn Bluetooth on. The app retries by itself in a few seconds.'),
      MeshV1Phase.unauthorized => l10n.t(
          'Permite Bluetooth pentru CrowdHops în Setări, apoi redeschide aplicația.',
          'Allow Bluetooth for CrowdHops in Settings, then reopen the app.'),
      MeshV1Phase.unsupported => l10n.t(
          'Telefonul nu poate face publicitate Bluetooth LE.',
          'This phone cannot advertise over Bluetooth LE.'),
      MeshV1Phase.failed => l10n.t(
          'Rețeaua nu a pornit. Eroarea este mai jos; aplicația reîncearcă singură.',
          'The mesh did not start. The error is below; the app retries by itself.'),
      MeshV1Phase.searching => s.links > 0
          ? l10n.t(
              'Există o conexiune Bluetooth, dar celălalt telefon nu a răspuns încă protocolului. Are aceeași versiune a aplicației?',
              'There is a Bluetooth connection, but the other phone has not answered the protocol yet. Is it on the same app version?')
          : l10n.t(
              'Bluetooth e pornit, dar nu se vede niciun telefon cu aplicația. Celălalt telefon are aplicația deschisă, pe aceeași variantă?',
              'Bluetooth is on, but no phone with the app is in sight. Is the other phone on the same build, with the app open?'),
      MeshV1Phase.connected => s.framesIn == 0
          ? l10n.t('Conectat, dar nu a sosit încă nimic.', 'Connected, but nothing has arrived yet.')
          : l10n.t('Conectat. Pachetele circulă.', 'Connected. Packets are flowing.'),
      MeshV1Phase.idle || MeshV1Phase.starting => l10n.t('Rețeaua pornește.', 'The mesh is starting.'),
    };

/// Diagnostics for a test on phones: where the transport is and what has
/// gone through it. Counts only.
class MeshV1Panel extends StatelessWidget {
  const MeshV1Panel(this.l10n, {super.key});

  final L10n l10n;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<MeshV1Status>(
      valueListenable: meshV1Status,
      builder: (context, s, _) {
        final rows = <(String, String)>[
          (l10n.t('Stare', 'State'), s.phase.name),
          (l10n.t('Telefoane conectate', 'Phones connected'), '${s.peers}'),
          (l10n.t('Conexiuni Bluetooth', 'Bluetooth links'), '${s.links}'),
          (l10n.t('Cadre trimise / primite', 'Frames out / in'), '${s.framesOut} / ${s.framesIn}'),
          (l10n.t('Pachete trimise / primite', 'Packets out / in'), '${s.packetsOut} / ${s.packetsIn}'),
          (l10n.t('Poziții trimise / primite', 'Positions out / in'), '${s.statesOut} / ${s.statesIn}'),
          (l10n.t('Evenimente păstrate', 'Events held'), '${s.stored}'),
          if (s.rejected.isNotEmpty) (l10n.t('Respinse', 'Refused'), s.rejected),
        ];
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                meshV1Label(s, l10n),
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 6),
              Text(
                _advice(s, l10n),
                style: const TextStyle(fontSize: 13, color: CrowdHopsColors.muted),
              ),
              const SizedBox(height: 14),
              for (final (name, value) in rows)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    children: [
                      Expanded(child: Text(name, style: const TextStyle(fontSize: 13))),
                      Text(
                        value,
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                ),
              if (s.error != null) ...[
                const SizedBox(height: 10),
                Text(
                  '${l10n.t("Ultima eroare", "Last error")}: ${s.error}',
                  style: const TextStyle(fontSize: 12, color: CrowdHopsColors.red),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}
