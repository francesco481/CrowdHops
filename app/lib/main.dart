import 'package:flutter/material.dart';
import 'domain/models.dart';
import 'services/mesh_service.dart';
import 'services/mock_mesh_service.dart';
import 'ui/screens/chat_screen.dart';
import 'ui/screens/map_screen.dart';
import 'ui/screens/radar_screen.dart';
import 'ui/screens/sos_screen.dart';
import 'ui/theme/crowdhops_theme.dart';
import 'ui/widgets/in_app_notification_banner.dart';
import 'ui/widgets/notifications_sheet.dart';
import 'ui/widgets/profile_sheet.dart';
import 'ui/widgets/top_status_bar.dart';

void main() {
  runApp(const CrowdHopsRoot());
}

class CrowdHopsRoot extends StatefulWidget {
  final MeshService? service;

  const CrowdHopsRoot({super.key, this.service});

  @override
  State<CrowdHopsRoot> createState() => _CrowdHopsRootState();
}

class _CrowdHopsRootState extends State<CrowdHopsRoot> {
  late final MeshService _service;
  late final bool _ownsService;
  int _tabIndex = 0;
  String? _radarFriendId;
  String? _chatConvId;

  @override
  void initState() {
    super.initState();
    _ownsService = widget.service == null;
    _service = widget.service ?? MockMeshService();
  }

  @override
  void dispose() {
    if (_ownsService) {
      _service.dispose();
    }
    super.dispose();
  }

  void _showQrModal(BuildContext context, String displayName) {
    showModalBottomSheet(
      context: context,
      backgroundColor: CrowdHopsColors.surface,
      builder: (_) => Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Adaugă prieteni',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            const Text(
              'Scanați codul față în față, fără internet',
              style: TextStyle(fontSize: 12, color: CrowdHopsColors.muted),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Icon(Icons.qr_code_2, size: 132, color: Colors.black),
            ),
            const SizedBox(height: 12),
            Text(
              displayName,
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 15,
              ),
            ),
            const SizedBox(height: 10),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'CrowdHops — Beach, Please!',
      debugShowCheckedModeBanner: false,
      theme: buildCrowdHopsTheme(),
      home: AnimatedBuilder(
        animation: _service,
        builder: (context, _) {
          final snapshot = _service.snapshot;
          final banner = snapshot.activeBanner;
          return Scaffold(
            body: SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 430),
                  child: Stack(
                    children: [
                      Column(
                        children: [
                          TopStatusBar(
                            snapshot: snapshot,
                            service: _service,
                            onOpenQr: () =>
                                _showQrModal(context, snapshot.me.fullName),
                            onOpenNotifications: () => showModalBottomSheet(
                              context: context,
                              isScrollControlled: true,
                              backgroundColor: CrowdHopsColors.surface,
                              builder: (_) => NotificationsSheet(
                                service: _service,
                                onOpenConversation: (convId) => setState(() {
                                  _chatConvId = convId;
                                  _tabIndex = 2;
                                }),
                              ),
                            ),
                            onOpenProfile: () => showModalBottomSheet(
                              context: context,
                              isScrollControlled: true,
                              backgroundColor: CrowdHopsColors.surface,
                              builder: (_) => ProfileSheet(service: _service),
                            ),
                          ),
                          if (snapshot.telemetry.relayRole ==
                              RelayRole.lastBreath)
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 16, vertical: 7),
                              color: CrowdHopsColors.red.withValues(alpha: 0.16),
                              child: const Text(
                                'Baterie scăzută (≤15%) — ultimul tău loc rămâne vizibil grupului.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFFFCA5A5),
                                ),
                              ),
                            ),
                          Expanded(
                            child: switch (_tabIndex) {
                              0 => MapScreen(
                                  snapshot: snapshot,
                                  service: _service,
                                  onOpenQr: () =>
                                      _showQrModal(context, snapshot.me.fullName),
                                  onOpenRadarFor: (id) => setState(() {
                                    _radarFriendId = id;
                                    _tabIndex = 1;
                                  }),
                                  onOpenChatFor: (id) => setState(() {
                                    _chatConvId = 'dm:$id';
                                    _tabIndex = 2;
                                  }),
                                ),
                              1 => RadarScreen(
                                  snapshot: snapshot,
                                  service: _service,
                                  initialFriendId: _radarFriendId,
                                ),
                              2 => ChatScreen(
                                  snapshot: snapshot,
                                  service: _service,
                                  initialConversationId: _chatConvId,
                                ),
                              _ => SosScreen(
                                  snapshot: snapshot,
                                  service: _service,
                                ),
                            },
                          ),
                        ],
                      ),
                      if (banner != null)
                        InAppNotificationBanner(
                          notification: banner,
                          onDismiss: _service.dismissNotificationBanner,
                          onTap: () {
                            _service.dismissNotificationBanner();
                            _service.markConversationRead(banner.conversationId);
                            setState(() {
                              _chatConvId = banner.conversationId;
                              _tabIndex = 2;
                            });
                          },
                        ),
                    ],
                  ),
                ),
              ),
            ),
            bottomNavigationBar: NavigationBar(
              selectedIndex: _tabIndex,
              onDestinationSelected: (i) => setState(() {
                if (i == 2) _chatConvId = null;
                _tabIndex = i;
              }),
              destinations: [
                const NavigationDestination(
                  icon: Icon(Icons.map_outlined),
                  label: 'Prieteni',
                ),
                const NavigationDestination(
                  icon: Icon(Icons.explore_outlined),
                  label: 'Radar',
                ),
                NavigationDestination(
                  icon: Badge(
                    isLabelVisible: snapshot.conversations
                            .fold<int>(0, (s, c) => s + c.unreadCount) >
                        0,
                    label: Text(
                      '${snapshot.conversations.fold<int>(0, (s, c) => s + c.unreadCount)}',
                    ),
                    backgroundColor: CrowdHopsColors.instaRose,
                    child: const Icon(Icons.chat_bubble_outline),
                  ),
                  label: 'Chat',
                ),
                const NavigationDestination(
                  icon: Icon(Icons.warning_amber_rounded,
                      color: CrowdHopsColors.red),
                  label: 'SOS',
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
