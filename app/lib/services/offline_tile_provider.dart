import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

/// Pre-bundled 100% offline OpenStreetMap raster tile pack for Costinești / Beach, Please!.
/// Zero HTTP requests at runtime — works identically on iOS, Android, macOS, and Web
/// even in Airplane Mode.
class OfflineMapPack {
  OfflineMapPack._();

  static const String regionName = 'Costinești';
  static const String tileUrlTemplate = 'assets/map_tiles/{z}_{x}_{y}.png';
  static const String fallbackAsset = 'assets/map_tiles/fallback.png';

  static const double minZoom = 13.0;
  static const int maxNativeZoom = 17;
  static const double maxZoom = 19.0;

  /// Bounding box covering Costinești, Beach, Please! grounds, beach, and approach roads.
  static final LatLngBounds bounds = LatLngBounds(
    const LatLng(43.938, 28.612),
    const LatLng(43.988, 28.672),
  );

  /// Creates an offline-only tile provider reading exclusively from bundled Flutter assets.
  static TileProvider createTileProvider() => AssetTileProvider();
}
