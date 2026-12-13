import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:permission_handler/permission_handler.dart';

class LocalPushBridge {
  static final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  static Future<bool>? _initialization;
  static String _permissionStatus = 'default';
  static int _nextNotificationId = 0;
  static bool _appInForeground = true;

  /// The messages already shown for each conversation, so a new one joins
  /// them in the same notification instead of adding another.
  static final Map<String, _Thread> _threads = {};
  static const int _maxLinesPerThread = 6;

  static bool get _isAndroid => defaultTargetPlatform == TargetPlatform.android;
  static bool get _isIOS => defaultTargetPlatform == TargetPlatform.iOS;
  static bool get _supported => !kIsWeb && (_isAndroid || _isIOS);

  @visibleForTesting
  static void resetForTest() {
    _initialization = null;
    _permissionStatus = 'default';
    _nextNotificationId = 0;
    _appInForeground = true;
    _threads.clear();
  }

  static String getPermissionStatus() =>
      _supported ? _permissionStatus : 'unsupported';

  static void setAppInForeground(bool foreground) {
    final cameBack = foreground && !_appInForeground;
    _appInForeground = foreground;
    // Back in the app: its own list shows what arrived, so the stacks start again.
    if (cameBack) unawaited(_clearThreads());
  }

  static Future<void> _clearThreads() async {
    if (_threads.isEmpty) return;
    final ids = [for (final t in _threads.values) t.id];
    _threads.clear();
    if (!_supported || _initialization == null) return;
    try {
      for (final id in ids) {
        await _plugin.cancel(id);
      }
    } catch (_) {
      // Already dismissed, or the OS notification service is unavailable.
    }
  }

  static Future<bool> _initialize() {
    if (!_supported) return Future.value(false);
    return _initialization ??= _performInitialization();
  }

  static Future<bool> _performInitialization() async {
    try {
      final initialized = await _plugin.initialize(
        const InitializationSettings(
          android: AndroidInitializationSettings('ic_notification'),
          iOS: DarwinInitializationSettings(
            requestAlertPermission: false,
            requestBadgePermission: false,
            requestSoundPermission: false,
          ),
        ),
      );
      if (initialized == true) return true;
    } catch (error) {
      debugPrint('Local notifications initialization failed: $error');
    }
    _initialization = null;
    return false;
  }

  static Future<String> refreshPermissionStatus() async {
    if (!await _initialize()) return getPermissionStatus();
    try {
      bool? enabled;
      if (_isAndroid) {
        enabled = await _plugin
            .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin>()
            ?.areNotificationsEnabled();
      } else if (_isIOS) {
        enabled = (await _plugin
                .resolvePlatformSpecificImplementation<
                    IOSFlutterLocalNotificationsPlugin>()
                ?.checkPermissions())
            ?.isEnabled;
      }
      if (enabled != null) {
        if (_isIOS && !enabled) {
          final status = await Permission.notification.status;
          _permissionStatus = status.isPermanentlyDenied ? 'denied' : 'default';
        } else {
          _permissionStatus = enabled ? 'granted' : 'denied';
        }
      }
    } catch (_) {
      // The OS notification service may be unavailable temporarily.
    }
    return getPermissionStatus();
  }

  static Future<bool> requestPermission() async {
    if (!_supported) return false;
    if (_isIOS) {
      // The OS prompt must not depend on local notification initialization.
      // If initialization fails, permission can still be granted and retried.
      try {
        if (await Permission.notification.isPermanentlyDenied) {
          _permissionStatus = 'denied';
          await openAppSettings();
          return false;
        }
      } catch (error) {
        debugPrint('Notification permission status check failed: $error');
      }
      try {
        final granted = await _plugin
            .resolvePlatformSpecificImplementation<
                IOSFlutterLocalNotificationsPlugin>()
            ?.requestPermissions(alert: true, badge: true, sound: true);
        _permissionStatus = granted == true ? 'granted' : 'denied';
        if (granted == true) await _initialize();
        return granted == true;
      } catch (error) {
        debugPrint('iOS notification permission request failed: $error');
        return false;
      }
    }
    if (!await _initialize()) return false;
    try {
      final granted = await _plugin
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>()
          ?.requestNotificationsPermission();
      _permissionStatus = granted == true ? 'granted' : 'denied';
      return granted == true;
    } catch (error) {
      debugPrint('Local notifications permission request failed: $error');
      return false;
    }
  }

  static void showPush({
    required String title,
    required String body,
    String iconUrl = 'icons/Icon-192.png',
    bool force = false,
    String? threadId,
    String? threadTitle,
    bool isGroup = false,
  }) {
    if (_appInForeground && !force) return;
    unawaited(_showPush(title, body, threadId, threadTitle, isGroup));
  }

  static Future<void> _showPush(
    String title,
    String body,
    String? threadId,
    String? threadTitle,
    bool isGroup,
  ) async {
    if (await refreshPermissionStatus() != 'granted') return;

    // Messages of one conversation share one notification on Android (the
    // new line is added under the earlier ones) and one stack on iPhone.
    _Thread? thread;
    if (threadId != null) {
      thread =
          _threads.putIfAbsent(threadId, () => _Thread(_nextNotificationId++));
      thread.lines.add(Message(body, DateTime.now(), Person(name: title)));
      if (thread.lines.length > _maxLinesPerThread) thread.lines.removeAt(0);
    }
    // iPhone stacks separate notifications by thread, so each needs its own id.
    final id = thread != null && _isAndroid ? thread.id : _nextNotificationId++;

    try {
      await _plugin.show(
        id,
        isGroup ? (threadTitle ?? title) : title,
        isGroup ? '$title: $body' : body,
        NotificationDetails(
          android: AndroidNotificationDetails(
            'crowdhops_messages',
            'CrowdHops messages',
            channelDescription: 'Incoming messages and CrowdHops alerts',
            importance: Importance.high,
            priority: Priority.high,
            category:
                thread != null ? AndroidNotificationCategory.message : null,
            styleInformation: thread == null
                ? null
                : MessagingStyleInformation(
                    const Person(name: 'Tu'),
                    conversationTitle: isGroup ? threadTitle : null,
                    groupConversation: isGroup,
                    messages: List.of(thread.lines),
                  ),
          ),
          iOS: DarwinNotificationDetails(
            presentAlert: true,
            presentBanner: true,
            presentList: true,
            presentSound: true,
            threadIdentifier: threadId,
          ),
        ),
      );
    } catch (error) {
      debugPrint('Local notification could not be shown: $error');
    }
  }
}

class _Thread {
  _Thread(this.id);
  final int id;
  final List<Message> lines = [];
}
