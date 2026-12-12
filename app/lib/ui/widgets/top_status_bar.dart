import 'package:flutter/material.dart';
import 'mesh_panel.dart';
import 'mesh_v1_panel.dart';
import '../../backend/live_tuning.dart';
import '../../backend/transport/mesh_v1_status.dart';
import '../../domain/l10n.dart';
import '../../domain/models.dart';
import '../../services/ditto_presence.dart';
import '../../services/mesh_service.dart';
import '../theme/crowdhops_theme.dart';

class TopStatusBar extends StatelessWidget {
  final DittoPresence presence;
  final MeshSnapshot snapshot;
  final MeshService service;
  final VoidCallback onOpenQr;
  final VoidCallback onOpenNotifications;
  final VoidCallback onOpenProfile;

  const TopStatusBar({
    super.key,
    required this.presence,
    required this.snapshot,
    required this.service,
    required this.onOpenQr,
    required this.onOpenNotifications,
    required this.onOpenProfile,
  });

  @override
  Widget build(BuildContext context) {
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
                      ListenableBuilder(
                        listenable: Listenable.merge([presence, meshV1Status]),
                        builder: (context, _) {
                          final reading = presence.value;
                          final label = switch (reading.phase) {
                            MeshPhase.setup => useDittoTransport
                                ? 'Ditto · ${l10n.t("neconfigurat", "not configured")}'
                                : useNativeTransport
                                    ? '${l10n.t("Radio propriu", "Own radio")} · '
                                        '${snapshot.telemetry.activeBlePeers} ${l10n.t("în jur", "nearby")}'
                                    : meshV1Label(meshV1Status.value, l10n),
                            MeshPhase.starting => 'Ditto · …',
                            MeshPhase.permissions => l10n.t(
                                'Verifică permisiunile', 'Check permissions'),
                            MeshPhase.authError =>
                              l10n.t('Eroare autentificare', 'Login failed'),
                            MeshPhase.failed =>
                              l10n.t('Eroare Ditto', 'Ditto error'),
                            MeshPhase.ready =>
                              'Mesh · ${reading.peers} ${l10n.t("vizibile", "visible")}',
                          };
                          return Tooltip(
                            message: l10n.t('Dispozitive mesh', 'Mesh devices'),
                            child: InkWell(
                              onTap: () => showModalBottomSheet<void>(
                                context: context,
                                isScrollControlled: true,
                                useSafeArea: true,
                                backgroundColor: CrowdHopsColors.surface,
                                builder: (_) => useMeshV1Transport
                                    ? MeshV1Panel(l10n)
                                    : MeshPanel(presence, l10n),
                              ),
                              child: SizedBox(
                                height: 34,
                                child: Row(children: [
                                  Icon(Icons.cell_tower,
                                      size: 17,
                                      color: sos.active
                                          ? CrowdHopsColors.red
                                          : CrowdHopsColors.mint),
                                  const SizedBox(width: 4),
                                  Flexible(
                                      child: Text(
                                          sos.active ? 'SOS · demo' : label,
                                          overflow: TextOverflow.ellipsis,
                                          style:
                                              const TextStyle(fontSize: 12))),
                                  const Icon(Icons.expand_more, size: 16),
                                ]),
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
                          color: CrowdHopsColors.accent,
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
                      color: CrowdHopsColors.onAccent,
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
