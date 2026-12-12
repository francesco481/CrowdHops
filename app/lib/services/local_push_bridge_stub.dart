class LocalPushBridge {
  static String getPermissionStatus() => 'unsupported';

  static Future<bool> requestPermission() async => false;

  static void showPush({
    required String title,
    required String body,
    String iconUrl = 'icons/Icon-192.png',
  }) {
    // On Android/iOS native builds, local BLE packet arrival invokes OS local notifications.
  }
}
