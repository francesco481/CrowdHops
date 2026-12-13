import 'dart:js_interop';
import 'dart:js_interop_unsafe';

@JS('Notification')
extension type _JSNotification._(JSObject _) implements JSObject {
  external static String get permission;
  external static JSPromise<JSString> requestPermission();
  external factory _JSNotification(
    String title,
    _JSNotificationOptions options,
  );
}

@JS()
@anonymous
extension type _JSNotificationOptions._(JSObject _) implements JSObject {
  external factory _JSNotificationOptions({
    String body,
    String icon,
    String badge,
  });
}

class LocalPushBridge {
  static bool get _supported {
    try {
      return globalContext.has('Notification');
    } catch (_) {
      return false;
    }
  }

  static String getPermissionStatus() {
    if (!_supported) return 'unsupported';
    try {
      return _JSNotification.permission;
    } catch (_) {
      return 'unsupported';
    }
  }

  static Future<String> refreshPermissionStatus() async =>
      getPermissionStatus();

  static void setAppInForeground(bool foreground) {}

  static Future<bool> requestPermission() async {
    if (!_supported) return false;
    try {
      final result = await _JSNotification.requestPermission().toDart;
      return result.toDart == 'granted';
    } catch (_) {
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
    if (!_supported) return;
    try {
      if (_JSNotification.permission != 'granted') return;
      _JSNotification(
        title,
        _JSNotificationOptions(
          body: body,
          icon: iconUrl,
          badge: iconUrl,
        ),
      );
    } catch (_) {
      // Ignore browser restriction errors when tab/PWA blocks background constructors
    }
  }
}
