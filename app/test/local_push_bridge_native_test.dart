import 'package:crowdhops/services/local_push_bridge_native.dart';
import 'package:crowdhops/main.dart';
import 'package:crowdhops/ui/widgets/in_app_notification_banner.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'support/demo_service.dart';

const _channel = MethodChannel('dexterous.com/flutter/local_notifications');
const _permissionsChannel =
    MethodChannel('flutter.baseflow.com/permissions/methods');

class _FakeNotificationOS {
  bool initializeResult = true;
  bool permission = false;
  bool? permissionRequestResult;
  bool failInitialize = false;
  bool failShow = false;
  bool failStatusCheck = false;
  int iosPermissionStatus = 0;
  int settingsOpened = 0;
  final calls = <MethodCall>[];

  Future<Object?> handle(MethodCall call) async {
    calls.add(call);
    switch (call.method) {
      case 'initialize':
        if (failInitialize) throw PlatformException(code: 'init_failed');
        return initializeResult;
      case 'areNotificationsEnabled':
        return permission;
      case 'checkPermissions':
        return <String, bool>{'isEnabled': permission};
      case 'requestNotificationsPermission':
      case 'requestPermissions':
        permission = permissionRequestResult ?? permission;
        if (call.method == 'requestPermissions') {
          iosPermissionStatus = permission ? 1 : 4;
        }
        return permission;
      case 'show':
        if (failShow) throw PlatformException(code: 'show_failed');
        return null;
      case 'cancel':
        return null;
    }
    throw PlatformException(code: 'unexpected_method', message: call.method);
  }

  Future<Object?> handlePermissions(MethodCall call) async {
    switch (call.method) {
      case 'checkPermissionStatus':
        if (failStatusCheck) throw PlatformException(code: 'status_failed');
        return iosPermissionStatus;
      case 'openAppSettings':
        settingsOpened++;
        return true;
    }
    throw PlatformException(code: 'unexpected_method', message: call.method);
  }

  int count(String method) =>
      calls.where((call) => call.method == method).length;

  List<Map<Object?, Object?>> shown() => calls
      .where((call) => call.method == 'show')
      .map((call) => Map<Object?, Object?>.from(call.arguments as Map))
      .toList();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _FakeNotificationOS os;

  setUp(() {
    os = _FakeNotificationOS();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, os.handle);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_permissionsChannel, os.handlePermissions);
    LocalPushBridge.resetForTest();
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    LocalPushBridge.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_permissionsChannel, null);
  });

  group('Android system notifications', () {
    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      AndroidFlutterLocalNotificationsPlugin.registerWith();
    });

    test('asks for permission only on request and uses a drawable icon',
        () async {
      os.permissionRequestResult = true;

      expect(LocalPushBridge.getPermissionStatus(), 'default');
      expect(await LocalPushBridge.refreshPermissionStatus(), 'denied');
      expect(os.count('requestNotificationsPermission'), 0);
      expect(await LocalPushBridge.requestPermission(), isTrue);
      expect(LocalPushBridge.getPermissionStatus(), 'granted');
      expect(os.count('initialize'), 1);
      expect(os.count('requestNotificationsPermission'), 1);
      expect(
          (os.calls.first.arguments as Map)['defaultIcon'], 'ic_notification');
    });

    test('shows only in background, with distinct IDs and high priority',
        () async {
      os.permission = true;
      LocalPushBridge.showPush(title: 'Alex', body: 'Salut');
      await pumpEventQueue();
      expect(os.shown(), isEmpty);

      LocalPushBridge.setAppInForeground(false);
      LocalPushBridge.showPush(title: 'Alex', body: 'Salut');
      LocalPushBridge.showPush(title: 'Mara', body: 'Unde ești?');
      await pumpEventQueue();

      final notifications = os.shown();
      expect(notifications.length, 2);
      expect(notifications.map((item) => item['id']), [0, 1]);
      expect(notifications.map((item) => item['title']), ['Alex', 'Mara']);
      expect(
          notifications.map((item) => item['body']), ['Salut', 'Unde ești?']);
      final details = notifications.first['platformSpecifics'] as Map;
      expect(details['channelId'], 'crowdhops_messages');
      expect(details['importance'], 4);
      expect(details['priority'], 1);
      expect(os.count('initialize'), 1);
    });

    test('messages of one conversation stack in one notification', () async {
      os.permission = true;
      LocalPushBridge.setAppInForeground(false);
      LocalPushBridge.showPush(
          title: 'Alex', body: 'Salut', threadId: 'dm:alex');
      LocalPushBridge.showPush(
          title: 'Alex', body: 'Unde ești?', threadId: 'dm:alex');
      LocalPushBridge.showPush(
          title: 'Mara', body: 'Vin acum', threadId: 'dm:mara');
      await pumpEventQueue();

      final shown = os.shown();
      expect(shown.length, 3);
      expect(shown[0]['id'], shown[1]['id'],
          reason: 'the second message from Alex updates the same notification');
      expect(shown[2]['id'], isNot(shown[0]['id']),
          reason: 'another person gets a notification of their own');
      final style =
          (shown[1]['platformSpecifics'] as Map)['styleInformation'] as Map;
      final lines = (style['messages'] as List).cast<Map>();
      expect(lines.map((m) => m['text']), ['Salut', 'Unde ești?']);
      expect((lines.first['person'] as Map)['name'], 'Alex');
      expect(style['groupConversation'], isFalse);
    });

    test('a group stacks under its name, each line with its sender', () async {
      os.permission = true;
      LocalPushBridge.setAppInForeground(false);
      LocalPushBridge.showPush(
          title: 'Alex',
          body: 'Hai la scenă',
          threadId: 'group:1',
          threadTitle: 'Gașca',
          isGroup: true);
      LocalPushBridge.showPush(
          title: 'Mara',
          body: 'Vin',
          threadId: 'group:1',
          threadTitle: 'Gașca',
          isGroup: true);
      await pumpEventQueue();

      final last = os.shown().last;
      expect(os.shown().first['id'], last['id']);
      expect(last['title'], 'Gașca');
      final style =
          (last['platformSpecifics'] as Map)['styleInformation'] as Map;
      expect(style['conversationTitle'], 'Gașca');
      expect(style['groupConversation'], isTrue);
      expect(
          (style['messages'] as List)
              .map((m) => ((m as Map)['person'] as Map)['name']),
          ['Alex', 'Mara']);
    });

    test(
        'a stack keeps only the latest lines and starts again after the app is opened',
        () async {
      os.permission = true;
      LocalPushBridge.setAppInForeground(false);
      for (var i = 1; i <= 8; i++) {
        LocalPushBridge.showPush(
            title: 'Alex', body: 'm$i', threadId: 'dm:alex');
      }
      await pumpEventQueue();
      Map styleOf(Map n) =>
          (n['platformSpecifics'] as Map)['styleInformation'] as Map;
      expect(
          (styleOf(os.shown().last)['messages'] as List)
              .map((m) => (m as Map)['text']),
          ['m3', 'm4', 'm5', 'm6', 'm7', 'm8']);
      final stackId = os.shown().last['id'];

      LocalPushBridge.setAppInForeground(true);
      await pumpEventQueue();
      expect(
          os.calls
              .where((c) => c.method == 'cancel')
              .map((c) => (c.arguments as Map)['id']),
          [stackId],
          reason: 'opening the app removes the stack');

      LocalPushBridge.setAppInForeground(false);
      LocalPushBridge.showPush(title: 'Alex', body: 'nou', threadId: 'dm:alex');
      await pumpEventQueue();
      expect(
          (styleOf(os.shown().last)['messages'] as List)
              .map((m) => (m as Map)['text']),
          ['nou']);
    });

    test(
        'blocked permission suppresses notification and picks up settings change',
        () async {
      LocalPushBridge.setAppInForeground(false);
      LocalPushBridge.showPush(title: 'Alex', body: 'Primul');
      await pumpEventQueue();
      expect(os.shown(), isEmpty);
      expect(LocalPushBridge.getPermissionStatus(), 'denied');

      os.permission = true;
      LocalPushBridge.showPush(title: 'Alex', body: 'Al doilea');
      await pumpEventQueue();
      expect(os.shown().single['body'], 'Al doilea');
      expect(LocalPushBridge.getPermissionStatus(), 'granted');
    });

    test('foreground confirmation can explicitly request a system notification',
        () async {
      os.permission = true;
      LocalPushBridge.showPush(title: 'Activat', body: 'Test', force: true);
      await pumpEventQueue();
      expect(os.shown().single['title'], 'Activat');
    });

    test('failed initialization does not permanently block later attempts',
        () async {
      os.initializeResult = false;
      expect(await LocalPushBridge.requestPermission(), isFalse);
      expect(os.count('requestNotificationsPermission'), 0);

      os.initializeResult = true;
      os.permissionRequestResult = true;
      expect(await LocalPushBridge.requestPermission(), isTrue);
      expect(os.count('initialize'), 2);
    });

    test('plugin exceptions do not lose messages or block a later notification',
        () async {
      os.failInitialize = true;
      expect(await LocalPushBridge.requestPermission(), isFalse);
      os.failInitialize = false;
      os.permission = true;
      LocalPushBridge.setAppInForeground(false);
      os.failShow = true;
      LocalPushBridge.showPush(title: 'Alex', body: 'Primul');
      await pumpEventQueue();
      os.failShow = false;
      LocalPushBridge.showPush(title: 'Alex', body: 'Al doilea');
      await pumpEventQueue();
      expect(os.shown().length, 2);
      expect(os.shown().last['body'], 'Al doilea');
    });

    test('concurrent permission checks initialize the plugin once', () async {
      os.permission = true;
      final results = await Future.wait([
        LocalPushBridge.refreshPermissionStatus(),
        LocalPushBridge.refreshPermissionStatus(),
      ]);
      expect(results, ['granted', 'granted']);
      expect(os.count('initialize'), 1);
    });

    testWidgets(
        'received message uses in-app banner in foreground and OS in background',
        (tester) async {
      os.permission = true;
      final service = demoService();
      addTearDown(service.dispose);
      await tester.pumpWidget(CrowdHopsRoot(service: service));

      await tester.runAsync(() async {
        service.simulateIncomingMessage();
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await tester.pump();
      expect(find.byType(InAppNotificationBanner), findsOneWidget);
      expect(os.shown(), isEmpty);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      service.dismissNotificationBanner();
      await tester.runAsync(() async {
        service.simulateIncomingMessage();
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await tester.pump();
      expect(os.shown().length, 1);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    });
  });

  group('iPhone system notifications', () {
    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      IOSFlutterLocalNotificationsPlugin.registerWith();
    });

    test(
        'does not prompt at initialization and requests alert, sound and badge',
        () async {
      os.permissionRequestResult = true;
      expect(await LocalPushBridge.refreshPermissionStatus(), 'default');
      final init = os.calls.first.arguments as Map;
      expect(init['requestAlertPermission'], isFalse);
      expect(init['requestSoundPermission'], isFalse);
      expect(init['requestBadgePermission'], isFalse);
      expect(os.count('requestPermissions'), 0);

      expect(await LocalPushBridge.requestPermission(), isTrue);
      final request = os.calls
          .firstWhere((call) => call.method == 'requestPermissions')
          .arguments as Map;
      expect(request['alert'], isTrue);
      expect(request['sound'], isTrue);
      expect(request['badge'], isTrue);
    });

    test('opens iPhone settings after notification permission was denied',
        () async {
      os.iosPermissionStatus = 4;
      expect(await LocalPushBridge.refreshPermissionStatus(), 'denied');

      expect(await LocalPushBridge.requestPermission(), isFalse);
      expect(os.settingsOpened, 1);
      expect(os.count('requestPermissions'), 0);

      os.iosPermissionStatus = 1;
      os.permission = true;
      expect(await LocalPushBridge.refreshPermissionStatus(), 'granted');
    });

    test('asks iOS permission even if notification initialization fails',
        () async {
      os.failInitialize = true;
      os.permissionRequestResult = true;

      expect(await LocalPushBridge.requestPermission(), isTrue);
      expect(os.count('requestPermissions'), 1);
      expect(LocalPushBridge.getPermissionStatus(), 'granted');
    });

    test('asks iOS permission even if the status check fails', () async {
      os.failStatusCheck = true;
      os.permissionRequestResult = true;

      expect(await LocalPushBridge.requestPermission(), isTrue);
      expect(os.count('requestPermissions'), 1);
    });

    testWidgets('asks on iPhone when onboarding is completed', (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      os.permissionRequestResult = true;
      final service = demoService(requireOnboarding: true);
      addTearDown(service.dispose);
      await tester.pumpWidget(CrowdHopsRoot(service: service));

      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), 'Elena');
      await tester.enterText(fields.at(1), 'Marin');
      await tester.tap(find.text('Continuă'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));

      expect(os.count('requestPermissions'), 1);
      expect(service.snapshot.me.needsOnboarding, isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = null;
    });

    test('shows lock-screen notification in background after permission',
        () async {
      os.permission = true;
      LocalPushBridge.setAppInForeground(false);
      LocalPushBridge.showPush(title: 'Vlad', body: 'La intrare');
      await pumpEventQueue();
      final notification = os.shown().single;
      expect(notification['title'], 'Vlad');
      expect(notification['body'], 'La intrare');
      final details = notification['platformSpecifics'] as Map;
      expect(details['presentAlert'], isTrue);
      expect(details['presentBanner'], isTrue);
      expect(details['presentList'], isTrue);
      expect(details['presentSound'], isTrue);
    });

    test(
        'on iPhone each message is its own notification in the conversation thread',
        () async {
      os.permission = true;
      LocalPushBridge.setAppInForeground(false);
      LocalPushBridge.showPush(title: 'Vlad', body: 'Unu', threadId: 'dm:vlad');
      LocalPushBridge.showPush(title: 'Vlad', body: 'Doi', threadId: 'dm:vlad');
      await pumpEventQueue();
      final shown = os.shown();
      expect(shown[0]['id'], isNot(shown[1]['id']));
      expect(
          shown.map((n) => (n['platformSpecifics'] as Map)['threadIdentifier']),
          ['dm:vlad', 'dm:vlad']);
    });

    test('denial and foreground both suppress the system notification',
        () async {
      LocalPushBridge.setAppInForeground(false);
      LocalPushBridge.showPush(title: 'Vlad', body: 'Blocat');
      await pumpEventQueue();
      expect(os.shown(), isEmpty);

      os.permission = true;
      LocalPushBridge.setAppInForeground(true);
      LocalPushBridge.showPush(title: 'Vlad', body: 'În aplicație');
      await pumpEventQueue();
      expect(os.shown(), isEmpty);
    });
  });

  test('desktop does not call the phone notification plugin', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    expect(LocalPushBridge.getPermissionStatus(), 'unsupported');
    expect(await LocalPushBridge.requestPermission(), isFalse);
    LocalPushBridge.showPush(title: 'Alex', body: 'Salut', force: true);
    await pumpEventQueue();
    expect(os.calls, isEmpty);
  });
}
