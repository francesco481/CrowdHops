import 'package:flutter_test/flutter_test.dart';
import 'package:mesh_probe/main.dart';

void main() {
  testWidgets('aplicația pornește', (t) async {
    await t.pumpWidget(const MeshApp(autoInit: false));
    expect(find.byType(MeshApp), findsOneWidget);
  });
}
