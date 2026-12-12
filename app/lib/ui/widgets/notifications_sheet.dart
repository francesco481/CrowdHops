import 'package:flutter/material.dart';
import '../../domain/geo.dart';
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

  Future<void> _requestPush() async {
    final granted = await LocalPushBridge.requestPermission();
    if (!mounted) return;
    setState(() {
      _perm = granted ? 'granted' : LocalPushBridge.getPermissionStatus();
    });
    if (granted) {
      LocalPushBridge.showPush(
        title: 'CrowdHops • Notificări active',
        body: 'Vei primi alerte Beach, Please! și mesaje chiar și cu ecranul blocat.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.service,
      builder: (context, _) {
        final snapshot = widget.service.snapshot;
        final items = snapshot.notifications;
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
                    const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Notificări',
                          style: TextStyle(
                              fontWeight: FontWeight.w800, fontSize: 17),
                        ),
                        Text(
                          'Push pe telefon + alerte în aplicație',
                          style: TextStyle(
                              fontSize: 12, color: CrowdHopsColors.muted),
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        TextButton(
                          onPressed: widget.service.markAllNotificationsRead,
                          child: const Text('Citite toate'),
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
                                  const Text(
                                    'Notificări Push (background / lock screen)',
                                    style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 13.5),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    _perm == 'granted'
                                        ? 'Permisiune acordată — primești Push instant'
                                        : _perm == 'denied'
                                            ? 'Blocate din setările browserului / telefonului'
                                            : 'Apasă Activează pentru notificări Push pe sistem',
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
                                  backgroundColor: CrowdHopsColors.instaRose,
                                  foregroundColor: Colors.white,
                                ),
                                onPressed: _requestPush,
                                child: const Text('Activează'),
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
                                label: const Text('Test mesaj nou'),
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
                                label: const Text('Test Lost & Found'),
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
                      ? const Padding(
                          padding: EdgeInsets.all(24),
                          child: Text(
                            'Nu ai notificări încă.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: CrowdHopsColors.muted),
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
                                    : CrowdHopsColors.instaRose;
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
                                                    n.createdAt, now),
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
