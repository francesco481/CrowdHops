import 'package:flutter/material.dart';
import '../../domain/l10n.dart';
import '../../domain/models.dart';
import '../../services/mesh_service.dart';
import '../theme/crowdhops_theme.dart';
import 'micro_interactions.dart';

class TopStatusBar extends StatelessWidget {
  final MeshSnapshot snapshot;
  final MeshService service;
  final VoidCallback onOpenNotifications;
  final VoidCallback onOpenProfile;

  const TopStatusBar({
    super.key,
    required this.snapshot,
    required this.service,
    required this.onOpenNotifications,
    required this.onOpenProfile,
  });

  @override
  Widget build(BuildContext context) {
    final me = snapshot.me;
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
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Row(
            children: [
              _BluetoothBadge(
                connected: snapshot.telemetry.activeBlePeers > 0,
                l10n: l10n,
              ),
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

/// Whether this phone is connected to at least one other phone over the
/// mesh. It replaces the status line and its details sheet.
class _BluetoothBadge extends StatelessWidget {
  final bool connected;
  final L10n l10n;

  const _BluetoothBadge({required this.connected, required this.l10n});

  @override
  Widget build(BuildContext context) {
    final label = connected
        ? l10n.t('Conectat prin Bluetooth', 'Connected over Bluetooth')
        : l10n.t('Niciun telefon conectat', 'No phone connected');
    return Tooltip(
      message: label,
      child: Semantics(
        label: label,
        child: Container(
          width: 36,
          height: 36,
          decoration: const BoxDecoration(
            color: CrowdHopsColors.surface2,
            shape: BoxShape.circle,
          ),
          child: SwapIcon(
            icon:
                connected ? Icons.bluetooth_connected : Icons.bluetooth_disabled,
            size: 18,
            color: connected ? CrowdHopsColors.mint : CrowdHopsColors.muted,
          ),
        ),
      ),
    );
  }
}
