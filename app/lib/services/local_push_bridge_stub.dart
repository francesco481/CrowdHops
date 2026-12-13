class LocalPushBridge {
  static String getPermissionStatus() => 'unsupported';

  static Future<String> refreshPermissionStatus() async => 'unsupported';

  static void setAppInForeground(bool foreground) {}

  static Future<bool> requestPermission() async => false;

  static void showPush({
    required String title,
    required String body,
    String iconUrl = 'icons/Icon-192.png',
    bool force = false,
    String? threadId,
    String? threadTitle,
    bool isGroup = false,
  }) {
    // On Android/iOS native builds, local BLE packet arrival invokes OS local notifications.
  }
}
