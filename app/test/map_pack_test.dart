import 'dart:io';
import 'dart:math' as math;

import 'package:crowdhops/domain/geo.dart';
import 'package:crowdhops/domain/models.dart';
import 'package:crowdhops/backend/transport/mesh_transport.dart';
import 'package:crowdhops/services/offline_tile_provider.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

void main() {
  test('the default map is Romexpo, București, and its tiles are bundled', () {
    expect(mapRegion, 'bucuresti');
    expect(OfflineMapPack.regionName, 'București');
    expect(OfflineMapPack.bounds.contains(const LatLng(44.4774, 26.0658)), isTrue,
        reason: 'Romexpo must be on the map');

    final folder = OfflineMapPack.tileUrlTemplate.split('/{z}').first;
    expect(File('pubspec.yaml').readAsStringSync(), contains('- $folder/'));
    for (final z in [13, 14, 15, 16, 17]) {
      // The tile under the anchor exists at every zoom the map offers.
      final n = 1 << z;
      final x = ((festivalAnchorLng + 180) / 360 * n).floor();
      final latRad = festivalAnchorLat * math.pi / 180;
      final y = ((1 - _asinhTan(latRad) / math.pi) / 2 * n).floor();
      expect(File('$folder/${z}_${x}_$y.png').existsSync(), isTrue,
          reason: 'missing tile $z/$x/$y');
    }
  });

  test('GPS at the venue lands on the map, a few metres from the anchor', () {
    // 100 m north and 100 m east of the anchor.
    final delta = gnssToDelta(festivalAnchorLat + 100 / 110574.0,
        festivalAnchorLng + 100 / (111320.0 * 0.7135))!;
    expect(delta.dy, closeTo(100, 1));
    expect(delta.dx, closeTo(100, 1));
    expect(OfflineMapPack.bounds.contains(deltaToLatLng(delta)), isTrue);
  });

  test('GPS and a tap on the map give the same position', () {
    const here = LatLng(44.4790, 26.0700);
    final fromGps = gnssToDelta(here.latitude, here.longitude)!;
    final fromTap = latLngToDelta(here);
    expect(fromGps.dx, fromTap.dx);
    expect(fromGps.dy, fromTap.dy);
    expect(fromGps, isA<GeoDelta4>());
  });
}

double _asinhTan(double rad) {
  // asinh(tan(x)); dart:math has no asinh.
  final t = math.tan(rad);
  return math.log(t + math.sqrt(t * t + 1));
}
