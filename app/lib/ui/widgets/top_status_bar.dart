import 'package:flutter/material.dart';
import '../../domain/l10n.dart';
import '../../domain/models.dart';
import '../../services/mesh_service.dart';
import '../../services/ditto_presence.dart';
import '../theme/crowdhops_theme.dart';

class TopStatusBar extends StatelessWidget {
  final DittoPresence presence;
  final VoidCallback onOpenLeader;
  final MeshSnapshot snapshot;
  final MeshService service;
  final VoidCallback onOpenQr;
  final VoidCallback onOpenNotifications;
  final VoidCallback onOpenProfile;

  const TopStatusBar({
    super.key,
    required this.presence,
    required this.onOpenLeader,
    required this.snapshot,
    required this.service,
    required this.onOpenQr,
    required this.onOpenNotifications,
    required this.onOpenProfile,
  });

  @override
  Widget build(BuildContext context) {
    final telemetry = snapshot.telemetry;
    final me = snapshot.me;
    final sos = snapshot.sos;
    final l10n = L10n(me.language);
    final unreadNotifs = snapshot.notifications.where((n) => !n.read).length;

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
      color: CrowdHopsColors.bg,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Row(
              children: [
                Image.asset(
                  'assets/images/nibiru_logo.png',
                  width: 38,
                  height: 32,
                  fit: BoxFit.contain,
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
                              'Demo · ${l10n.statusSubtitle(
                                sosActive: sos.active,
                                offline: telemetry.networkMode ==
                                    NetworkMode.meshOffline,
                                peers: telemetry.activeBlePeers,
                              )}',
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: CrowdHopsColors.muted,
                              ),
                            ),
                          ),
                        ],
                      ),
                      ValueListenableBuilder<MeshReading>(
                        valueListenable: presence,
                        builder: (context, reading, _) {
                          final leader = reading.election.leader;
                          final label = switch (reading.phase) {
                            MeshPhase.setup => 'Lider test · neconfigurat',
                            MeshPhase.starting => 'Lider test · conectare…',
                            MeshPhase.authError => 'Lider test · autentificare eșuată',
                            MeshPhase.failed => 'Lider test · eroare Ditto',
                            MeshPhase.ready => leader == null
                                ? 'Lider test · așteptăm telefoane'
                                : 'Lider: ${leader.label} · '
                                    '${reading.election.ranked.length} telefoane',
                          };
                          return InkWell(
                            onTap: onOpenLeader,
                            child: Text(label,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: leader == null
                                    ? CrowdHopsColors.muted
                                    : CrowdHopsColors.mint,
                              ),
                            ),
                          );
                        },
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
              Stack(
                clipBehavior: Clip.none,
                children: [
                  _IconBtn(
                    icon: Icons.notifications_none,
                    onTap: onOpenNotifications,
                  ),
                  if (unreadNotifs > 0)
                    Positioned(
                      right: -1,
                      top: -1,
                      child: Container(
                        width: 10,
                        height: 10,
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          color: CrowdHopsColors.instaRose,
                        ),
                      ),
                    ),
                ],
              ),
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
