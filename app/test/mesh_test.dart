import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:crowdhops/domain/geo.dart';
import 'package:crowdhops/domain/models.dart';
import 'package:crowdhops/main.dart';
import 'support/demo_service.dart';
import 'package:crowdhops/services/offline_tile_provider.dart';
import 'package:crowdhops/ui/widgets/profile_sheet.dart';
import 'package:latlong2/latlong.dart';

void main() {
  test('OfflineMapPack uses bundled local assets with zero HTTP URLs', () {
    expect(OfflineMapPack.tileUrlTemplate.startsWith('assets/map_tiles'), true);
    expect(OfflineMapPack.tileUrlTemplate.contains('http'), false);
    expect(
      OfflineMapPack.bounds.contains(
        const LatLng(festivalAnchorLat, festivalAnchorLng),
      ),
      true,
    );
  });
  test('GeoDelta4 clamps coordinates to Int16 festival range', () {
    final clamped = clampGeoDelta4(45000.4, -99000.9);
    expect(clamped.dx, 32767);
    expect(clamped.dy, -32767);
  });

  test('computeRelayRole enforces 45%/30%/15% hysteresis', () {
    expect(computeRelayRole(50, false, RelayRole.leaf), RelayRole.relay);
    expect(computeRelayRole(35, false, RelayRole.relay), RelayRole.relay);
    expect(computeRelayRole(35, false, RelayRole.leaf), RelayRole.leaf);
    expect(computeRelayRole(28, false, RelayRole.relay), RelayRole.leaf);
    expect(computeRelayRole(15, false, RelayRole.leaf), RelayRole.lastBreath);
    expect(computeRelayRole(10, true, RelayRole.lastBreath), RelayRole.relay);
  });

  test('the service on simulation: SOS first, spoofed alerts rejected, rename wipes',
      () async {
    Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 80));
    final service = demoService();
    // From the demo data, before the simulation changes any zone.
    final recs = computeSmartMeetings(
      service.snapshot.me,
      service.snapshot.friends,
      service.snapshot.zones,
    );
    await service.initialize();
    final before = service.snapshot.messages
        .where((m) => m.conversationId == 'channel:official')
        .length;

    // An alert not signed by the organizer never reaches the channel.
    service.injectOfficialAlert('Fake', spoofed: true);
    await settle();
    expect(
      service.snapshot.messages
          .where((m) => m.conversationId == 'channel:official')
          .length,
      before,
    );
    expect(service.snapshot.messages.any((m) => m.text == 'Fake'), isFalse);

    service.triggerSos();
    await settle();
    expect(service.snapshot.sos.active, true);
    expect(service.snapshot.messages.first.type, PacketType.sos);
    expect(service.snapshot.messages.first.priority, QoSPriority.criticalP0);

    service.dismissNotificationBanner();
    expect(service.snapshot.activeBanner, isNull);

    expect(recs.isNotEmpty, true);
    expect(recs.first.zoneName, isNot('Main Stage'));
    service.proposeSmartMeeting('group:squad-bp42', recs.first);
    expect(service.snapshot.activeMeeting?.zoneName, recs.first.zoneName);

    final friendId = service.snapshot.friends.first.id;
    service.toggleLostPhone(friendId);
    expect(service.snapshot.friends.first.isLostPhone, true);
    service.toggleLostPhone(friendId);
    expect(service.snapshot.friends.first.isLostPhone, false);

    final extraGroup = service.createGroup('Camping Nord');
    expect(service.snapshot.conversations.any((c) => c.id == extraGroup), true);
    service.leaveGroup(extraGroup);
    expect(service.snapshot.conversations.any((c) => c.id == extraGroup), false);

    // Changing the name disconnects from all friends and leaves all groups.
    service.updateProfile(firstName: 'Radu', lastName: 'Ionescu');
    expect(service.snapshot.me.fullName, 'Radu Ionescu');
    expect(service.snapshot.friends, isEmpty);
    expect(
      service.snapshot.conversations
          .where((c) => c.kind == ConversationKind.group),
      isEmpty,
    );
    expect(service.snapshot.messages, isEmpty);
    await settle();

    // A real organizer alert does arrive, and raises the banner.
    service.notifyLostItemFoundByName();
    await settle();
    expect(
      service.snapshot.messages.any((m) => m.text.contains('Radu Ionescu')),
      true,
    );
    expect(service.snapshot.activeBanner, isNotNull);
    expect(service.snapshot.activeBanner!.isOfficial, true);
    service.dispose();
  });

  testWidgets('CrowdHopsRoot switches across all 4 tabs cleanly', (tester) async {
    final service = demoService();
    await tester.pumpWidget(CrowdHopsRoot(service: service));

    expect(find.text('Invită'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.add).last);
    await tester.pump();
    await tester.tap(find.byIcon(Icons.remove));
    await tester.pump();

    await tester.tap(find.text('Radar'));
    await tester.pumpAndSettle();
    expect(find.text('Find Me Flash'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Mara');
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byType(Card), matching: find.text('Mara')), findsOneWidget);
    expect(find.textContaining('Alex ·'), findsNothing);

    await tester.tap(find.text('Chat'));
    await tester.pumpAndSettle();
    expect(find.text('DM'), findsOneWidget);
    expect(find.text('Squad #BP42'), findsOneWidget);
    expect(find.text('Beach, Please! Official & SOS'), findsOneWidget);

    await tester.tap(find.text('SOS'));
    await tester.pumpAndSettle();
    expect(find.text('Ce s-a întâmplat? (opțional)'), findsOneWidget);
    // The medical card is below the SOS card on a short screen.
    await tester.dragUntilVisible(
      find.text('Fișă Medicală'),
      find.byType(ListView).first,
      const Offset(0, -200),
    );
    expect(find.text('Fișă Medicală'), findsOneWidget);

    service.setLanguage(AppLanguage.en);
    await tester.pumpAndSettle();
    expect(find.text('Medical ID'), findsOneWidget);
    expect(find.text('Friends'), findsOneWidget);

    service.dispose();
  });

  testWidgets('Fresh install requires first and last name onboarding before entering app',
      (tester) async {
    // The register screen is taller than the default test surface and has a
    // looping background animation, so the test uses a phone-sized surface
    // and fixed pumps instead of pumpAndSettle.
    await tester.binding.setSurfaceSize(const Size(430, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final service = demoService(requireOnboarding: true);
    await tester.pumpWidget(CrowdHopsRoot(service: service));

    expect(find.text('Bun venit la CrowdHops'), findsOneWidget);
    expect(find.text('Invită'), findsNothing);

    // Submitting empty shows validation error and stays on onboarding.
    await tester.tap(find.text('Continuă'));
    await tester.pump();
    expect(find.textContaining('prenumele'), findsWidgets);
    expect(service.snapshot.me.needsOnboarding, true);

    // Entering first & last name completes onboarding and enters main app.
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'Elena');
    await tester.enterText(fields.at(1), 'Marin');
    await tester.tap(find.text('Continuă'));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }

    expect(service.snapshot.me.needsOnboarding, false);
    expect(service.snapshot.me.fullName, 'Elena Marin');
    expect(find.text('Invită'), findsOneWidget);

    service.dispose();
  });

  testWidgets('ProfileSheet shows hourglass & delete progress bar on rename confirmation',
      (tester) async {
    final service = demoService();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProfileSheet(service: service),
        ),
      ),
    );

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'Vladut');
    await tester.enterText(fields.at(1), 'Ionescu');
    await tester.ensureVisible(find.text('Salvează numele'));
    await tester.tap(find.text('Salvează numele'));
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isFalse);

    expect(find.text('Schimbi numele și prenumele?'), findsOneWidget);
    await tester.tap(find.text('Deconectează și salvează'));
    await tester.pump();

    // Hourglass + delete progress bar visible during wipe sequence
    expect(find.byIcon(Icons.hourglass_top_rounded), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.text('Se șterg datele...'), findsOneWidget);

    // Advance through all wipe steps to 100% completion
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 550));
    await tester.pump(const Duration(milliseconds: 550));
    await tester.pumpAndSettle();

    expect(find.text('Totul s-a terminat!'), findsOneWidget);
    expect(find.text('100%'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
    expect(service.snapshot.me.fullName, 'Vladut Ionescu');
    expect(service.snapshot.friends, isEmpty);

    await tester.tap(find.text('Gata'));
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isFalse);
    expect(find.text('Totul s-a terminat!'), findsNothing);

    service.dispose();
  });
}
