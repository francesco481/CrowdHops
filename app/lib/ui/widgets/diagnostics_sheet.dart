import 'package:flutter/material.dart';
import '../../domain/models.dart';
import '../../services/mesh_service.dart';
import '../theme/crowdhops_theme.dart';

class DiagnosticsSheet extends StatelessWidget {
  final MeshService service;

  const DiagnosticsSheet({super.key, required this.service});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: service,
      builder: (context, _) {
        final snapshot = service.snapshot;
        final telemetry = snapshot.telemetry;
        final me = snapshot.me;

        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Mesh Engine & Simulator',
                          style: TextStyle(
                              fontWeight: FontWeight.w800, fontSize: 16),
                        ),
                        Text(
                          'Testare fără backend • Protocol v1 (Dual-Plane BLE)',
                          style: TextStyle(
                              fontSize: 12, color: CrowdHopsColors.muted),
                        ),
                      ],
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(13),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'TELEMETRIE PROTOCOL (0 SERVERE)',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: CrowdHopsColors.muted,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 16,
                          runSpacing: 8,
                          children: [
                            _Stat(
                              label: 'GPS Relativ (4B)',
                              value: 'dx: ${me.delta.dx}m, dy: ${me.delta.dy}m',
                            ),
                            _Stat(
                              label: 'ID Efemer (15m)',
                              value: telemetry.ephemeralIdHex,
                            ),
                            _Stat(
                              label: 'Forward / Dedup',
                              value:
                                  '${telemetry.packetsForwarded} / ${telemetry.packetsDeduped}',
                            ),
                            _Stat(
                              label: 'Anti-Spam',
                              value: '${telemetry.packetsRateLimited} respinse',
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(13),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'BATTERY-AWARE ROUTING (${telemetry.batteryPct}%)',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: CrowdHopsColors.muted,
                          ),
                        ),
                        Slider(
                          min: 5,
                          max: 100,
                          value: telemetry.batteryPct.toDouble(),
                          activeColor: CrowdHopsColors.instaRose,
                          onChanged: (v) => service.setBatteryPct(v.round()),
                        ),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton(
                                onPressed: () =>
                                    service.setCharging(!telemetry.isCharging),
                                child: Text(telemetry.isCharging
                                    ? 'Powerbank: ON'
                                    : 'Powerbank: OFF'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: OutlinedButton(
                                onPressed: () => service.setNetworkMode(
                                  telemetry.networkMode ==
                                          NetworkMode.meshOffline
                                      ? NetworkMode.onlineFailover
                                      : NetworkMode.meshOffline,
                                ),
                                child: Text(
                                  telemetry.networkMode ==
                                          NetworkMode.meshOffline
                                      ? 'Mesh Offline'
                                      : '4G Online',
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(13),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'TEST SECURITATE ALERTE (ED25519)',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: CrowdHopsColors.muted,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: ElevatedButton(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: CrowdHopsColors.instaRose,
                                  foregroundColor: Colors.white,
                                ),
                                onPressed: () {
                                  service.injectOfficialAlert(
                                    'Atenție! Vânt puternic în 20 min, urmați indicatoarele spre ieșirile Nord/Sud.',
                                  );
                                  Navigator.of(context).pop();
                                },
                                child: const Text('Alertă Validă'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: ElevatedButton(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: CrowdHopsColors.red,
                                  foregroundColor: Colors.white,
                                ),
                                onPressed: () => service.injectOfficialAlert(
                                  'Alertă falsă',
                                  spoofed: true,
                                ),
                                child: const Text('Alertă Falsificată'),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _Stat extends StatelessWidget {
  final String label;
  final String value;

  const _Stat({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: const TextStyle(fontSize: 11, color: CrowdHopsColors.muted)),
        Text(value,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
      ],
    );
  }
}
