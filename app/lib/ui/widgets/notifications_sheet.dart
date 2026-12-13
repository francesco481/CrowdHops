import 'package:flutter/material.dart';
import '../../domain/geo.dart';
import '../../domain/l10n.dart';
import '../../services/local_push_bridge.dart';
import '../../services/mesh_service.dart';
import '../theme/crowdhops_theme.dart';

class NotificationsSheet extends StatefulWidget {
  final MeshService service;
  final ValueChanged<String> onOpenConversation;

  const NotificationsSheet({
    super.key,
    required this.service,
    required this.onOpenConversation,
  });

  @override
  State<NotificationsSheet> createState() => _NotificationsSheetState();
}

class _NotificationsSheetState extends State<NotificationsSheet> {
  String _perm = LocalPushBridge.getPermissionStatus();

  @override
  void initState() {
    super.initState();
    _refreshPermission();
  }

  Future<void> _refreshPermission() async {
    final status = await LocalPushBridge.refreshPermissionStatus();
    if (mounted) setState(() => _perm = status);
  }

  Future<void> _requestPush(L10n l10n) async {
    final granted = await LocalPushBridge.requestPermission();
    if (!mounted) return;
    setState(() {
      _perm = granted ? 'granted' : LocalPushBridge.getPermissionStatus();
    });
    if (granted) {
      LocalPushBridge.showPush(
        force: true,
        title: l10n.t('CrowdHops • Notificări active', 'CrowdHops • Notifications active'),
        body: l10n.t(
          'Vei primi notificări pentru mesajele și alertele care ajung în aplicație.',
          'You will receive notifications for messages and alerts delivered to the app.',
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.service,
      builder: (context, _) {
        final snapshot = widget.service.snapshot;
        final l10n = L10n(snapshot.me.language);
        final items = snapshot.notifications.where((n) => !n.read).toList();
        final now = DateTime.now();

        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.notificationsTitle,
                          style: const TextStyle(
                              fontWeight: FontWeight.w800, fontSize: 17),
                        ),
                        Text(
                          l10n.notificationsSub,
                          style: const TextStyle(
                              fontSize: 12, color: CrowdHopsColors.muted),
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        TextButton(
                          onPressed: widget.service.markAllNotificationsRead,
                          child: Text(l10n.markAllRead),
                        ),
                        IconButton(
                          onPressed: () => Navigator.of(context).pop(),
                          icon: const Icon(Icons.close),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    l10n.pushCardTitle,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 13.5),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    l10n.pushStatus(_perm),
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: _perm == 'granted'
                                          ? CrowdHopsColors.mint
                                          : CrowdHopsColors.muted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (_perm != 'granted')
                              ElevatedButton(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: CrowdHopsColors.accent,
                                  foregroundColor: CrowdHopsColors.onAccent,
                                ),
                                onPressed: () => _requestPush(l10n),
                                child: Text(l10n.enableBtn),
                              ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: () {
                                  Navigator.of(context).pop();
                                  widget.service.simulateIncomingMessage();
                                },
                                icon: const Icon(Icons.mark_chat_unread,
                                    size: 15),
                                label: Text(l10n.testNewMsgBtn),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: () {
                                  Navigator.of(context).pop();
                                  widget.service.notifyLostItemFoundByName();
                                },
                                icon: const Icon(Icons.verified, size: 15),
                                label: Text(l10n.testLostFoundBtn),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Flexible(
                  child: items.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            l10n.noNotifications,
                            textAlign: TextAlign.center,
                            style:
                                const TextStyle(color: CrowdHopsColors.muted),
                          ),
                        )
                      : ListView.separated(
                          shrinkWrap: true,
                          itemCount: items.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(height: 8),
                          itemBuilder: (_, idx) {
                            final n = items[idx];
                            final color = n.isSos
                                ? CrowdHopsColors.red
                                : n.isOfficial
                                    ? CrowdHopsColors.verified
                                    : CrowdHopsColors.accent;
                            return InkWell(
                              onTap: () {
                                Navigator.of(context).pop();
                                widget.onOpenConversation(n.conversationId);
                              },
                              borderRadius: BorderRadius.circular(16),
                              child: Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: CrowdHopsColors.surface,
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(
                                    color: n.read
                                        ? CrowdHopsColors.border
                                        : color.withValues(alpha: 0.45),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      n.isSos
                                          ? Icons.warning_amber_rounded
                                          : n.isOfficial
                                              ? Icons.verified
                                              : Icons.chat_bubble_outline,
                                      size: 18,
                                      color: color,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            mainAxisAlignment:
                                                MainAxisAlignment.spaceBetween,
                                            children: [
                                              Expanded(
                                                child: Text(
                                                  n.title,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontWeight: FontWeight.w800,
                                                    fontSize: 13.5,
                                                  ),
                                                ),
                                              ),
                                              Text(
                                                formatAgeSeconds(
                                                    n.createdAt, now,
                                                    isEn: l10n.isEn),
                                                style: const TextStyle(
                                                  fontSize: 11,
                                                  color: CrowdHopsColors.muted,
                                                ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            n.body,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 12,
                                              color: CrowdHopsColors.muted,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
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
