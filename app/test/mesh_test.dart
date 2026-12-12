import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:crowdhops/domain/geo.dart';
import 'package:crowdhops/domain/models.dart';
import 'package:crowdhops/main.dart';
import 'package:crowdhops/services/mock_mesh_service.dart';

void main() {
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

  test('MockMeshService prioritizes SOS P0 and rejects spoofed alerts', () {
    final service = MockMeshService(autoTick: false);
    final before = service.snapshot.telemetry.packetsRateLimited;

    service.injectOfficialAlert('Fake', spoofed: true);
    expect(service.snapshot.telemetry.packetsRateLimited, before + 1);

    service.triggerSos();
    expect(service.snapshot.sos.active, true);
    expect(service.snapshot.messages.first.type, PacketType.sos);
    expect(service.snapshot.messages.first.priority, QoSPriority.criticalP0);
    service.dispose();
  });

  testWidgets('CrowdHopsRoot switches across all 4 tabs cleanly', (tester) async {
    final service = MockMeshService(autoTick: false);
    await tester.pumpWidget(CrowdHopsRoot(service: service));

    expect(find.text('RADAR SQUAD (OFFLINE)'), findsOneWidget);

    await tester.tap(find.text('Hartă'));
    await tester.pumpAndSettle();
    expect(find.text('HARTĂ OFFLINE COSTINEȘTI (0 NET)'), findsOneWidget);

    await tester.tap(find.text('Mesh Chat'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.send), findsOneWidget);

    await tester.tap(find.text('SOS'));
    await tester.pumpAndSettle();
    expect(find.text('HOLD SOS'), findsOneWidget);

    service.dispose();
  });
}
