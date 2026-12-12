import 'package:flutter/material.dart';
import '../../domain/models.dart';
import '../theme/crowdhops_theme.dart';

class TopStatusBar extends StatelessWidget {
  final MeshSnapshot snapshot;
  final VoidCallback onOpenDiagnostics;

  const TopStatusBar({
    super.key,
    required this.snapshot,
    required this.onOpenDiagnostics,
  });

  @override
  Widget build(BuildContext context) {
    final telemetry = snapshot.telemetry;
    final me = snapshot.me;
    final sos = snapshot.sos;

    final String relayLabel;
    final Color relayColor;
    switch (telemetry.relayRole) {
      case RelayRole.relay:
        relayLabel = 'Super-Node Relay';
        relayColor = CrowdHopsColors.neon;
      case RelayRole.leaf:
        relayLabel = 'Leaf Only (<45%)';
        relayColor = CrowdHopsColors.amber;
      case RelayRole.lastBreath:
        relayLabel = 'Last Breath (<15%)';
        relayColor = CrowdHopsColors.red;
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      decoration: const BoxDecoration(
        color: CrowdHopsColors.surface,
        border: Border(bottom: BorderSide(color: CrowdHopsColors.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Container(
                    width: 9,
                    height: 9,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: sos.active
                          ? CrowdHopsColors.red
                          : CrowdHopsColors.neon,
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Text(
                    'CrowdHops',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                  ),
                  const SizedBox(width: 6),
                  const Text(
                    'Beach, Please!',
                    style: TextStyle(
                      fontSize: 11,
                      color: CrowdHopsColors.muted,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              OutlinedButton.icon(
                onPressed: onOpenDiagnostics,
                icon: const Icon(Icons.tune, size: 14),
                label: const Text('Engine', style: TextStyle(fontSize: 12)),
                style: OutlinedButton.styleFrom(
                  foregroundColor: CrowdHopsColors.text,
                  side: const BorderSide(color: CrowdHopsColors.border),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  minimumSize: Size.zero,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _Pill(
                icon: telemetry.networkMode == NetworkMode.meshOffline
                    ? Icons.bluetooth
                    : Icons.wifi,
                label: telemetry.networkMode == NetworkMode.meshOffline
                    ? 'Mesh Offline • ${telemetry.activeBlePeers} peers'
                    : '4G Failover Ready',
                color: telemetry.networkMode == NetworkMode.meshOffline
                    ? CrowdHopsColors.neon
                    : CrowdHopsColors.amber,
              ),
              _Pill(
                icon: telemetry.isCharging
                    ? Icons.battery_charging_full
                    : Icons.battery_std,
                label: '${telemetry.batteryPct}% • $relayLabel',
                color: relayColor,
              ),
              if (telemetry.anchorCorrected)
                _Pill(
                  icon: Icons.anchor,
                  label: telemetry.nearestAnchorName ?? 'Anchor GPS',
                  color: CrowdHopsColors.pink,
                ),
              if (me.ghostMode)
                const _Pill(
                  icon: Icons.visibility_off,
                  label: 'Ghost',
                  color: CrowdHopsColors.amber,
                ),
              _Pill(
                icon: Icons.fingerprint,
                label: 'ID ${telemetry.ephemeralIdHex.substring(0, 6)}',
                color: CrowdHopsColors.muted,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;

  const _Pill({required this.icon, required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.40)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}
