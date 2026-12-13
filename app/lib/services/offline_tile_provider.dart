import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

/// Pre-bundled 100% offline OpenStreetMap raster tile pack: the Romexpo area
/// of București, drawn by `tool/render_map_tiles.py` from OpenStreetMap data.
/// Zero HTTP requests at runtime — works identically on iOS, Android, macOS, and Web
/// even in Airplane Mode.
class OfflineMapPack {
  OfflineMapPack._();

  static const String regionName = 'București';
  static const String tileUrlTemplate = 'assets/map_tiles/{z}_{x}_{y}.png';
  static const String fallbackAsset = 'assets/map_tiles/fallback.png';

  static const double minZoom = 13.0;
  static const int maxNativeZoom = 17;
  static const double maxZoom = 19.0;

  /// The area the tiles cover: about 3.3 km around Romexpo.
  static final LatLngBounds bounds = LatLngBounds(
    const LatLng(44.462, 26.045),
    const LatLng(44.492, 26.087),
  );

  /// Creates an offline-only tile provider reading exclusively from bundled Flutter assets.
  static TileProvider createTileProvider() => AssetTileProvider();
}
