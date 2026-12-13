import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'backend/live_tuning.dart';
import 'backend/local_mesh_service.dart';
import 'backend/transport/mesh_v1_factory.dart';
import 'crypto/key_vault.dart';
import 'domain/l10n.dart';
import 'domain/models.dart';
import 'services/local_push_bridge.dart';
import 'services/mesh_service.dart';
import 'ui/screens/chat_screen.dart';
import 'ui/screens/map_screen.dart';
import 'ui/screens/onboarding_screen.dart';
import 'ui/screens/radar_screen.dart';
import 'ui/screens/sos_screen.dart';
import 'ui/theme/crowdhops_theme.dart';
import 'ui/widgets/friend_qr_sheet.dart';
import 'ui/widgets/in_app_notification_banner.dart';
import 'ui/widgets/micro_interactions.dart';
import 'ui/widgets/notifications_sheet.dart';
import 'ui/widgets/profile_sheet.dart';
import 'ui/widgets/screen_fit.dart';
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

bool get _isPhone =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);

class _CrowdHopsRootState extends State<CrowdHopsRoot>
    with WidgetsBindingObserver {
  late final MeshService _service;
  late final bool _ownsService;
  int _tabIndex = 0;
  String? _radarFriendId;
  String? _chatConvId;
  String? _activeFriendReqId;
  bool _notificationPermissionAsked = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ownsService = widget.service == null;
    // A phone talks to other phones through the team's own mesh protocol.
    // Web and desktop have no such radio and run the built-in simulator.
    _service = widget.service ??
        LocalMeshService(
          keyVault: KeyVault(SecureSecretStore()),
          // Positions follow the phone within about a second; the router's
          // per-sender budget is sized for that (see live_tuning.dart).
          positionThrottle: livePositionThrottle(),
          router: liveRouter(),
          transport: _isPhone ? createMeshV1Transport() : null,
          requireOnboarding: true,
        );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // On screen the in-app banner announces a message; off screen the system does.
    LocalPushBridge.setAppInForeground(state == AppLifecycleState.resumed);
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(_service.flushLastKnownLocation());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_ownsService) {
      _service.dispose();
    }
    super.dispose();
  }

  void _showQrModal(BuildContext context, String displayName, L10n l10n) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: CrowdHopsColors.surface,
      builder: (_) => FriendQrSheet(
        service: _service,
        l10n: l10n,
        onOpenChat: (convId) => setState(() {
          _chatConvId = convId;
          _tabIndex = 2;
        }),
      ),
    );
  }

  void _maybeShowFriendRequestDialog(
    BuildContext context,
    MeshSnapshot snapshot,
    L10n l10n,
  ) {
    if (snapshot.me.needsOnboarding || snapshot.pendingFriendRequests.isEmpty) {
      return;
    }
    final req = snapshot.pendingFriendRequests.first;
    if (_activeFriendReqId == req.contactId) return;
    _activeFriendReqId = req.contactId;

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final accepted = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          backgroundColor: CrowdHopsColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
            side: const BorderSide(color: CrowdHopsColors.border),
          ),
          title: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: CrowdHopsColors.igGradient,
                ),
                child: const Icon(
                  Icons.person_add_alt_1_rounded,
                  color: CrowdHopsColors.onAccent,
                  size: 19,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  l10n.friendRequestTitle,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const ConfettiSuccessCheck(size: 46),
              const SizedBox(height: 6),
              Text(
                l10n.friendRequestBody(req.name),
                style: const TextStyle(
                  fontSize: 13.5,
                  color: CrowdHopsColors.muted,
                  height: 1.35,
                ),
              ),
              const SizedBox(height: 14),
              TouchTilt3D(
                glareRadius: BorderRadius.circular(14),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: CrowdHopsColors.surface2,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: CrowdHopsColors.mint.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Column(
                    children: [
                      Text(
                        l10n.safetyCodeLabel,
                        style: const TextStyle(
                          fontSize: 11,
                          color: CrowdHopsColors.muted,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      PopNumberText(
                        req.safetyCode,
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 2,
                          color: CrowdHopsColors.mint,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(l10n.declineFriendBtn),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: CrowdHopsColors.mint,
                foregroundColor: Colors.black,
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(
                l10n.acceptFriendBtn,
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
      );
      if (!mounted) return;
      _activeFriendReqId = null;
      if (accepted == true) {
        await _service.acceptFriendRequest(req.contactId);
      } else {
        _service.declineFriendRequest(req.contactId);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'CrowdHops — Beach, Please!',
      debugShowCheckedModeBanner: false,
      theme: buildCrowdHopsTheme(),
      // Every screen, sheet and dialog follows the phone's width.
      builder: (context, child) => ScreenFit(child: child ?? const SizedBox()),
      home: AnimatedBuilder(
        animation: _service,
        builder: (context, _) {
          final snapshot = _service.snapshot;
          if (snapshot.me.needsOnboarding) {
            return OnboardingScreen(service: _service);
          }
          if (_isPhone && _ownsService && !_notificationPermissionAsked) {
            _notificationPermissionAsked = true;
            WidgetsBinding.instance.addPostFrameCallback((_) async {
              if (mounted && _service.snapshot.me.notificationsEnabled) {
                if (defaultTargetPlatform == TargetPlatform.iOS) {
                  final status = await LocalPushBridge.refreshPermissionStatus();
                  if (mounted && status == 'default') {
                    await LocalPushBridge.requestPermission();
                  }
                } else {
                  unawaited(LocalPushBridge.requestPermission());
                }
              }
            });
          }
          final banner = snapshot.activeBanner;
          final l10n = L10n(snapshot.me.language);
          _maybeShowFriendRequestDialog(context, snapshot, l10n);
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
                              child: Text(
                                l10n.lastBreathBannerFor(
                                    ghostMode: snapshot.me.ghostMode),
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
                                  onOpenQr: () => _showQrModal(
                                      context, snapshot.me.fullName, l10n),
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
                                  onFriendSelected: (id) =>
                                      setState(() => _radarFriendId = id),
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
            // The QR button sits in the middle of the bottom bar, raised a
            // little above it. It hides while the keyboard is open, so it
            // never floats over what is being typed.
            floatingActionButtonLocation: const _RaisedCenterDocked(),
            floatingActionButton: MediaQuery.viewInsetsOf(context).bottom > 0
                ? null
                : SizedBox(
                    width: 62,
                    height: 62,
                    child: FloatingActionButton(
                      heroTag: 'crowdhops-qr',
                      shape: const CircleBorder(
                        side: BorderSide(color: CrowdHopsColors.bg, width: 4),
                      ),
                      elevation: 3,
                      backgroundColor: CrowdHopsColors.accent,
                      foregroundColor: CrowdHopsColors.onAccent,
                      tooltip: l10n.t('Codul meu QR', 'My QR code'),
                      onPressed: () =>
                          _showQrModal(context, snapshot.me.fullName, l10n),
                      child: const Icon(Icons.qr_code_2, size: 30),
                    ),
                  ),
            bottomNavigationBar: NavigationBar(
              // Slot 2 is the empty place under the QR button; the four tabs
              // are slots 0, 1, 3 and 4.
              selectedIndex: _tabIndex < 2 ? _tabIndex : _tabIndex + 1,
              onDestinationSelected: (slot) {
                if (slot == 2) return;
                final tab = slot > 2 ? slot - 1 : slot;
                setState(() {
                  if (tab == 2) _chatConvId = null;
                  _tabIndex = tab;
                });
              },
              destinations: [
                NavigationDestination(
                  icon: const Icon(Icons.map_outlined),
                  selectedIcon: const Icon(Icons.map, color: Colors.white),
                  label: l10n.navFriends,
                ),
                NavigationDestination(
                  icon: const Icon(Icons.explore_outlined),
                  selectedIcon: const Icon(Icons.explore, color: Colors.white),
                  label: l10n.navRadar,
                ),
                const NavigationDestination(
                  enabled: false,
                  icon: SizedBox(width: 24, height: 24),
                  label: '',
                ),
                NavigationDestination(
                  icon: Badge(
                    isLabelVisible: snapshot.conversations
                            .fold<int>(0, (s, c) => s + c.unreadCount) >
                        0,
                    label: PopNumberText(
                      '${snapshot.conversations.fold<int>(0, (s, c) => s + c.unreadCount)}',
                    ),
                    backgroundColor: CrowdHopsColors.accent,
                    textColor: CrowdHopsColors.onAccent,
                    child: const Icon(Icons.chat_bubble_outline),
                  ),
                  selectedIcon: Badge(
                    isLabelVisible: snapshot.conversations
                            .fold<int>(0, (s, c) => s + c.unreadCount) >
                        0,
                    label: PopNumberText(
                      '${snapshot.conversations.fold<int>(0, (s, c) => s + c.unreadCount)}',
                    ),
                    backgroundColor: CrowdHopsColors.accent,
                    textColor: CrowdHopsColors.onAccent,
                    child: const Icon(Icons.chat_bubble, color: Colors.white),
                  ),
                  label: l10n.navChat,
                ),
                NavigationDestination(
                  icon: const Icon(Icons.warning_amber_rounded,
                      color: CrowdHopsColors.red),
                  selectedIcon: const Icon(Icons.warning_amber_rounded,
                      color: CrowdHopsColors.red),
                  label: l10n.navSos,
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Centres the button on the bottom bar and lets it rise a little above the
/// bar's top edge, instead of the half-height of the standard docked place.
class _RaisedCenterDocked extends FloatingActionButtonLocation {
  const _RaisedCenterDocked();

  static const double _rise = 14;

  @override
  Offset getOffset(ScaffoldPrelayoutGeometry geometry) => Offset(
        (geometry.scaffoldSize.width - geometry.floatingActionButtonSize.width) / 2,
        geometry.contentBottom - _rise,
      );
}
