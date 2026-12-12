import 'package:flutter/material.dart';
import '../../domain/models.dart';
import '../../services/mesh_service.dart';
import '../theme/crowdhops_theme.dart';

class TopStatusBar extends StatelessWidget {
  final MeshSnapshot snapshot;
  final MeshService service;
  final VoidCallback onOpenQr;
  final VoidCallback onOpenProfile;

  const TopStatusBar({
    super.key,
    required this.snapshot,
    required this.service,
    required this.onOpenQr,
    required this.onOpenProfile,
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
          Expanded(
            child: Row(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    gradient: CrowdHopsColors.igGradient,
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
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'CrowdHops',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontWeight: FontWeight.w800, fontSize: 17),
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
                          Expanded(
                            child: Text(
                              sos.active
                                  ? 'SOS trimis'
                                  : telemetry.networkMode ==
                                          NetworkMode.meshOffline
                                      ? 'Offline Mesh · ${telemetry.activeBlePeers} aproape'
                                      : 'Online',
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: CrowdHopsColors.muted,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Row(
            children: [
              _IconBtn(icon: Icons.qr_code, onTap: onOpenQr),
              const SizedBox(width: 8),
              InkWell(
                onTap: onOpenProfile,
                borderRadius: BorderRadius.circular(18),
                child: Container(
                  width: 36,
                  height: 36,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: CrowdHopsColors.igGradient,
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    me.initials,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                      fontSize: 12,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _IconBtn extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;

  const _IconBtn({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        width: 36,
        height: 36,
        decoration: const BoxDecoration(
          color: CrowdHopsColors.surface2,
          shape: BoxShape.circle,
        ),
        child: Icon(icon, size: 17, color: CrowdHopsColors.text),
      ),
    );
  }
}
