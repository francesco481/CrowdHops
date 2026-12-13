import 'package:crowdhops/ui/widgets/micro_interactions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('PopNumberText & SwapIcon settle cleanly with single finder',
      (tester) async {
    var count = 142;
    var connected = false;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) => Scaffold(
            body: Column(
              children: [
                PopNumberText('$count m'),
                SwapIcon(
                  icon: connected
                      ? Icons.bluetooth_connected
                      : Icons.bluetooth_disabled,
                ),
                ElevatedButton(
                  onPressed: () => setState(() {
                    count = 135;
                    connected = true;
                  }),
                  child: const Text('Update'),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    expect(find.text('142 m'), findsOneWidget);
    expect(find.byIcon(Icons.bluetooth_disabled), findsOneWidget);

    await tester.tap(find.text('Update'));
    await tester.pump();
    // Even mid-animation, only a single Text & Icon exist in the widget tree.
    expect(find.text('135 m'), findsOneWidget);
    expect(find.text('142 m'), findsNothing);
    expect(find.byIcon(Icons.bluetooth_connected), findsOneWidget);

    await tester.pumpAndSettle();
    expect(find.text('135 m'), findsOneWidget);
  });

  testWidgets('ConfettiSuccessCheck, ErrorShake, DissolveClearButton, TouchTilt3D, and SpringToastEntrance settle cleanly',
      (tester) async {
    var cleared = false;
    String? err;
    var trigger = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) => Scaffold(
            body: Column(
              children: [
                const ConfettiSuccessCheck(),
                TouchTilt3D(
                  glareRadius: BorderRadius.circular(12),
                  child: const SizedBox(width: 120, height: 120),
                ),
                SpringToastEntrance(
                  toastKey: 't-$trigger',
                  child: const Text('Toast Ready'),
                ),
                ErrorShake(
                  errorText: err,
                  shakeTrigger: trigger,
                  child: const Text('Form Box'),
                ),
                DissolveClearButton(
                  visible: true,
                  onClear: () => cleared = true,
                ),
                ElevatedButton(
                  onPressed: () => setState(() {
                    err = 'Invalid';
                    trigger++;
                  }),
                  child: const Text('Shake'),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();
    expect(find.text('Toast Ready'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.cancel_rounded));
    await tester.pumpAndSettle();
    expect(cleared, isTrue);

    await tester.tap(find.text('Shake'));
    await tester.pump(const Duration(milliseconds: 80));
    await tester.pumpAndSettle();
    expect(find.text('Form Box'), findsOneWidget);
  });
}
