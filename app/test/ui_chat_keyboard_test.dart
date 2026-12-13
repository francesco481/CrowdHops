import 'package:crowdhops/domain/models.dart';
import 'package:crowdhops/ui/screens/chat_screen.dart';
import 'package:crowdhops/ui/screens/map_screen.dart';
import 'package:crowdhops/ui/widgets/profile_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/demo_service.dart';

MeshSnapshot _withMessages(MeshSnapshot base, List<MeshMessage> messages) {
  return MeshSnapshot(
    me: base.me,
    friends: base.friends,
    zones: base.zones,
    conversations: base.conversations,
    messages: messages,
    activeBanner: base.activeBanner,
    notifications: base.notifications,
    activeMeeting: base.activeMeeting,
    sos: base.sos,
    telemetry: base.telemetry,
    pendingFriendRequests: base.pendingFriendRequests,
  );
}

void main() {
  testWidgets(
      'map shortcut strip shows avatars without friend names or distances',
      (tester) async {
    final service = demoService();
    await service.initialize();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: MapScreen(
          snapshot: service.snapshot,
          service: service,
          onOpenQr: () {},
          onOpenRadarFor: (_) {},
          onOpenChatFor: (_) {},
        ),
      ),
    ));
    final strip = find.byKey(const Key('map-squad-strip'));
    expect(find.descendant(of: strip, matching: find.text('Invită')),
        findsOneWidget);
    for (final friend in service.snapshot.friends) {
      expect(
          find.descendant(
              of: strip, matching: find.textContaining(friend.name)),
          findsNothing);
    }
    service.dispose();
  });

  testWidgets('tapping outside the chat composer closes the keyboard',
      (tester) async {
    final service = demoService();
    await service.initialize();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ChatScreen(
          snapshot: service.snapshot,
          service: service,
          initialConversationId: 'group:squad-bp42',
        ),
      ),
    ));

    await tester.tap(find.byType(TextField));
    await tester.pump();
    expect(tester.testTextInput.isVisible, isTrue);
    await tester
        .tap(find.text('Suntem în fața turnului stânga, lângă luminile neon.'));
    await tester.pump();
    expect(tester.testTextInput.isVisible, isFalse);
    service.dispose();
  });

  testWidgets('an outgoing message returns a long chat to its latest item',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(430, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final service = demoService();
    await service.initialize();
    final base = service.snapshot;
    const conversationId = 'group:squad-bp42';
    final time = DateTime(2026, 12, 13);
    final history = List.generate(
      35,
      (i) => MeshMessage(
        msgId: 'history-$i',
        conversationId: conversationId,
        type: PacketType.squadChat,
        priority: QoSPriority.normalP2,
        ttl: 6,
        hopCount: 0,
        senderId: 'f-alex',
        senderName: 'Alex',
        text: 'Mesaj vechi $i',
        timestamp: time.add(Duration(seconds: i)),
        verifiedEd25519: false,
        encryptedE2EE: true,
        hopTrace: const [],
      ),
    );
    Widget screen(MeshSnapshot snapshot) => MaterialApp(
          home: Scaffold(
            body: ChatScreen(
              snapshot: snapshot,
              service: service,
              initialConversationId: conversationId,
            ),
          ),
        );
    await tester.pumpWidget(
        screen(_withMessages(base, [...base.messages, ...history])));
    final listFinder =
        find.byWidgetPredicate((w) => w is ListView && w.reverse);
    final list = tester.widget<ListView>(listFinder);
    list.controller!.jumpTo(500);
    await tester.pump();
    expect(list.controller!.offset, greaterThan(0));

    final latest = MeshMessage(
      msgId: 'sent-now',
      conversationId: conversationId,
      type: PacketType.squadChat,
      priority: QoSPriority.normalP2,
      ttl: 6,
      hopCount: 0,
      senderId: base.me.id,
      senderName: 'Tu',
      text: 'Mesajul trimis acum',
      timestamp: time.add(const Duration(minutes: 1)),
      verifiedEd25519: false,
      encryptedE2EE: true,
      hopTrace: const [],
    );
    await tester.pumpWidget(
        screen(_withMessages(base, [...base.messages, ...history, latest])));
    await tester.pump();
    await tester.pumpAndSettle();
    final updatedList = tester.widget<ListView>(listFinder);
    expect(updatedList.controller!.offset, closeTo(0, 1));
    expect(find.text('Mesajul trimis acum'), findsOneWidget);
    service.dispose();
  });

  testWidgets('saving the profile name leaves the keyboard closed',
      (tester) async {
    final service = demoService();
    await service.initialize();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: ProfileSheet(service: service)),
    ));
    final fields = find.byType(TextField);
    await tester.enterText(fields.first, service.snapshot.me.firstName);
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.ensureVisible(find.text('Salvează numele'));
    await tester.tap(find.text('Salvează numele'));
    await tester.pump();
    expect(tester.testTextInput.isVisible, isFalse);
    service.dispose();
  });
}
