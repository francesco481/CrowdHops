// The interface on phones of different sizes: nothing overflows, the layout
// is always done at the design width, and the bottom bar works.
import 'package:crowdhops/main.dart';
import 'package:crowdhops/services/mock_mesh_service.dart';
import 'package:crowdhops/ui/widgets/screen_fit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const phones = <String, Size>{
  'small (iPhone SE 1st gen)': Size(320, 568),
  'narrow Android': Size(360, 740),
  'iPhone 14': Size(390, 844),
  'iPhone Pro Max': Size(430, 932),
};

/// Gives the test a screen of [size] logical points, as a phone reports it.
void usePhone(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
}

void main() {
  test('the scale follows the width on phones and stops at tablets', () {
    expect(ScreenFit.scaleFor(390), 1);
    expect(ScreenFit.scaleFor(320), closeTo(0.82, 0.01));
    expect(ScreenFit.scaleFor(430), closeTo(1.10, 0.01));
    expect(ScreenFit.scaleFor(200), 0.75, reason: 'never smaller than this');
    expect(ScreenFit.scaleFor(600), 1, reason: 'tablets are not scaled');
    expect(ScreenFit.scaleFor(1280), 1);
  });

  for (final phone in phones.entries) {
    testWidgets('every tab fits on a ${phone.key} screen', (tester) async {
      usePhone(tester, phone.value);
      final service = MockMeshService(autoTick: false);
      addTearDown(service.dispose);
      await tester.pumpWidget(CrowdHopsRoot(service: service));
      await tester.pump(const Duration(milliseconds: 300));

      // The screens are laid out at the design width whatever the phone.
      final inner = MediaQuery.of(tester.element(find.byType(Scaffold).first)).size;
      expect(inner.width, closeTo(ScreenFit.designWidth, 0.5));
      expect(inner.height / inner.width,
          closeTo(phone.value.height / phone.value.width, 0.01));

      // A layout overflow anywhere fails the test by itself.
      for (final tab in ['Radar', 'Chat', 'SOS', 'Prieteni']) {
        await tester.tap(find.text(tab));
        await tester.pump(const Duration(milliseconds: 400));
        expect(tester.takeException(), isNull, reason: 'tab $tab');
      }
    });
  }

  testWidgets('the QR button is in the middle of the bottom bar and opens the code',
      (tester) async {
    usePhone(tester, const Size(390, 844));
    final service = MockMeshService(autoTick: false);
    addTearDown(service.dispose);
    await tester.pumpWidget(CrowdHopsRoot(service: service));
    await tester.pump(const Duration(milliseconds: 300));

    final button = find.byType(FloatingActionButton);
    expect(button, findsOneWidget);
    final centre = tester.getCenter(button);
    final bar = tester.getRect(find.byType(NavigationBar));
    expect(centre.dx, closeTo(390 / 2, 1));
    expect(centre.dy, greaterThan(bar.top), reason: 'it sits in the bar');
    expect(tester.getRect(button).top, lessThan(bar.top),
        reason: 'and rises a little above it');
    // No tab label is hidden under it.
    for (final tab in ['Prieteni', 'Radar', 'Chat', 'SOS']) {
      expect(tester.getRect(button).overlaps(tester.getRect(find.text(tab))), isFalse,
          reason: tab);
    }
    // The old place of the QR button now shows the Bluetooth state.
    expect(find.byIcon(Icons.bluetooth_connected).evaluate().length +
        find.byIcon(Icons.bluetooth_disabled).evaluate().length, 1);

    await tester.tap(button);
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(BottomSheet), findsOneWidget);
  });
}
