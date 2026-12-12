import 'package:flutter/material.dart';
import '../../domain/models.dart';
import '../../services/mesh_service.dart';
import '../theme/crowdhops_theme.dart';

class TopStatusBar extends StatelessWidget {
  final MeshSnapshot snapshot;
  final MeshService service;
  final VoidCallback onOpenQr;
  final VoidCallback onOpenDiagnostics;

  const TopStatusBar({
    super.key,
    required this.snapshot,
    required this.service,
    required this.onOpenQr,
    required this.onOpenDiagnostics,
  });

  @override
  Widget build(BuildContext context) {
    final telemetry = snapshot.telemetry;
    final me = snapshot.me;
    final sos = snapshot.sos;

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
      color: CrowdHopsColors.bg,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  gradient: const LinearGradient(
                    colors: [CrowdHopsColors.bpCoral, Color(0xFFF59E0B)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                ),
                alignment: Alignment.center,
                child: const Text(
                  'BP',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w900,
                    fontSize: 12,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'CrowdHops',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
                  ),
                  Row(
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: sos.active
                              ? CrowdHopsColors.red
                              : CrowdHopsColors.mint,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        sos.active
                            ? 'SOS trimis'
                            : telemetry.networkMode == NetworkMode.meshOffline
                                ? 'Offline Mesh · ${telemetry.activeBlePeers} aproape'
                                : 'Online',
                        style: const TextStyle(
                          fontSize: 12,
                          color: CrowdHopsColors.muted,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          Row(
            children: [
              _IconBtn(
                icon: me.ghostMode ? Icons.visibility_off : Icons.visibility,
                highlight: me.ghostMode ? CrowdHopsColors.bpGold : null,
                onTap: service.toggleGhostMode,
              ),
              const SizedBox(width: 8),
              _IconBtn(icon: Icons.qr_code, onTap: onOpenQr),
              const SizedBox(width: 8),
              _IconBtn(icon: Icons.tune, onTap: onOpenDiagnostics),
            ],
          ),
        ],
      ),
    );
  }
}

class _IconBtn extends StatelessWidget {
  final IconData icon;
  final Color? highlight;
  final VoidCallback onTap;

  const _IconBtn({required this.icon, this.highlight, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: CrowdHopsColors.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: highlight?.withValues(alpha: 0.5) ?? CrowdHopsColors.border,
          ),
        ),
        child: Icon(icon, size: 17, color: highlight ?? CrowdHopsColors.text),
      ),
    );
  }
}
