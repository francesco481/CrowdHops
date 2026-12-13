import 'dart:math' as math;

import 'package:crowdhops/domain/models.dart';
import 'package:crowdhops/backend/crypto/mesh_crypto.dart';
import 'package:crowdhops/backend/local_mesh_service.dart';
import 'package:crowdhops/backend/transport/loopback_sim_transport.dart';
import 'package:crowdhops/backend/storage/local_store.dart';
import 'package:crowdhops/ui/screens/radar_screen.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class RadarTestService extends LocalMeshService {
  RadarTestService()
      : super(
          transport: LoopbackSimTransport(
            crypto: MeshCrypto(),
            squadRootKey: kDefaultSquadRootKey,
            autoTick: false,
          ),
          storeFactory: () async => InMemoryMeshStore(),
          autoTick: false,
        );

  @override
  bool get usesSimulatedLocations => false;

  @override
  bool hasLocationFix = false;
}

void main() {
  testWidgets(
      'Radar follows the selected friend using shared fixes and heading',
      (tester) async {
    final service = RadarTestService();
    addTearDown(service.dispose);
    final messenger = tester.binding.defaultBinaryMessenger;
    const channel = MethodChannel('crowdhops/heading');
    const codec = StandardMethodCodec();
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    messenger.setMockMethodCallHandler(channel, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final seed = service.snapshot;
    final alex = seed.friends.firstWhere((f) => f.name == 'Alex').copyWith(
          delta: const GeoDelta4(dx: 30, dy: 40),
          positionUpdatedAt: DateTime.now(),
        );
    final mara = seed.friends.firstWhere((f) => f.name == 'Mara');
    final locatedMara = mara.copyWith(
      delta: const GeoDelta4(dx: 100, dy: 0),
      positionUpdatedAt: DateTime.now(),
    );

    Future<void> render(FriendNode friend) => tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: RadarScreen(
                service: service,
                initialFriendId: mara.id,
                snapshot: MeshSnapshot(
                  me: seed.me.copyWith(
                    language: AppLanguage.en,
                    delta: const GeoDelta4(dx: 0, dy: 0),
                  ),
                  friends: [alex, friend],
                  zones: seed.zones,
                  conversations: seed.conversations,
                  messages: seed.messages,
                  notifications: seed.notifications,
                  sos: seed.sos,
                  telemetry: seed.telemetry,
                ),
              ),
            ),
          ),
        );

    double? arrowAngle() {
      final dial = find.ancestor(
        of: find.text('100 m'),
        matching: find.byWidgetPredicate(
          (widget) => widget is CustomPaint && widget.painter != null,
        ),
      );
      final dynamic painter = tester.widget<CustomPaint>(dial.first).painter;
      return painter.targetAngleRad as double?;
    }

    Future<void> sendHeading(double degrees) async {
      await messenger.handlePlatformMessage(
        channel.name,
        codec.encodeSuccessEnvelope(degrees),
        null,
      );
      await tester.pump();
    }

    await render(mara);
    expect(find.text('Waiting for your GPS location'), findsOneWidget);
    service.hasLocationFix = true;
    await render(mara);
    expect(find.text('Waiting for your friend’s location'), findsOneWidget);
    expect(find.text('50 m'), findsNothing);
    await render(locatedMara);
    expect(find.text('100 m'), findsOneWidget);
    expect(arrowAngle(), isNull);
    await sendHeading(0);
    expect(arrowAngle(), closeTo(math.pi / 2, 0.0001));
    await sendHeading(90);
    expect(arrowAngle(), closeTo(0, 0.0001));

    // When Mara turns ON Ghost Mode, even if she previously had coordinates,
    // Radar hides both her distance and compass arrow immediately.
    final ghostMara = locatedMara.copyWith(isGhost: true);
    await render(ghostMara);
    expect(find.text('100 m'), findsNothing);
    expect(find.text('Ghost Mode · location hidden'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Mara · Ghost'), findsOneWidget);

    await render(locatedMara);
    await tester.enterText(find.byType(TextField), 'Alex');
    await tester.pump();
    expect(find.text('100 m'), findsOneWidget);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Alex · 50 m'));
    await tester.pump();
    expect(find.text('50 m'), findsOneWidget);
    expect(find.text('100 m'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
