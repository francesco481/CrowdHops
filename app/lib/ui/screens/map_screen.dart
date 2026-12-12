import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import '../../domain/geo.dart';
import '../../domain/l10n.dart';
import '../../domain/models.dart';
import '../../services/mesh_service.dart';
import '../../services/offline_tile_provider.dart';
import '../theme/crowdhops_theme.dart';

class MapScreen extends StatefulWidget {
  final MeshSnapshot snapshot;
  final MeshService service;
  final VoidCallback onOpenQr;
  final ValueChanged<String> onOpenRadarFor;
  final ValueChanged<String> onOpenChatFor;

  const MapScreen({
    super.key,
    required this.snapshot,
    required this.service,
    required this.onOpenQr,
    required this.onOpenRadarFor,
    required this.onOpenChatFor,
  });

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  final MapController _mapController = MapController();
  String? _selectedId;
  double _currentZoom = 16.3;

  static Gradient _avatarGradient(String id) {
    return switch (id) {
      'f-alex' => const LinearGradient(
          colors: [CrowdHopsColors.flare, CrowdHopsColors.flareDark]),
      'f-mara' =>
        const LinearGradient(colors: [CrowdHopsColors.sky, Color(0xFF7FC4F0)]),
      'f-vlad' => const LinearGradient(
          colors: [CrowdHopsColors.mint, CrowdHopsColors.sky]),
      _ => CrowdHopsColors.igGradient,
    };
  }

  void _focusOn(LatLng target, [double zoom = 16.8]) {
    _currentZoom = zoom.clamp(OfflineMapPack.minZoom, OfflineMapPack.maxZoom);
    _mapController.move(target, _currentZoom);
  }

  void _zoomBy(double delta) {
    final center = _mapController.camera.center;
    _currentZoom = (_mapController.camera.zoom + delta)
        .clamp(OfflineMapPack.minZoom, OfflineMapPack.maxZoom);
    _mapController.move(center, _currentZoom);
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = widget.snapshot;
    final me = snapshot.me;
    final l10n = L10n(me.language);
    final friends = snapshot.friends;
    final selected = friends.isEmpty
        ? null
        : friends.firstWhere(
            (f) => f.id == _selectedId,
            orElse: () => friends.first,
          );
    final now = DateTime.now();
    final myLatLng = deltaToLatLng(me.delta);

    return Stack(
      children: [
        // 100% Offline bundled OpenStreetMap tiles (Costinești) + Dark Mode + KDE Heatmap
        Positioned.fill(
          child: FlutterMap(
            mapController: _mapController,
            options: MapOptions(
              initialCenter: const LatLng(festivalAnchorLat, festivalAnchorLng),
              initialZoom: _currentZoom,
              minZoom: OfflineMapPack.minZoom,
              maxZoom: OfflineMapPack.maxZoom,
              cameraConstraint: CameraConstraint.contain(
                bounds: OfflineMapPack.bounds,
              ),
              interactionOptions: const InteractionOptions(
                flags: InteractiveFlag.all,
              ),
              backgroundColor: const Color(0xFF0D0F14),
              onPositionChanged: (pos, _) {
                _currentZoom = pos.zoom;
              },
              onTap: widget.service.usesSimulatedLocations || _tapToMove
                  ? (_, latLng) =>
                      widget.service.setMyDelta(latLngToDelta(latLng))
                  : null,
            ),
            children: [
              TileLayer(
                urlTemplate: OfflineMapPack.tileUrlTemplate,
                fallbackUrl: OfflineMapPack.fallbackAsset,
                tileProvider: OfflineMapPack.createTileProvider(),
                minNativeZoom: OfflineMapPack.minZoom.toInt(),
                maxNativeZoom: OfflineMapPack.maxNativeZoom,
              ),
              if (_showCrowdHeatmap)
                _GaussianHeatmapLayer(zones: snapshot.zones),
              MarkerLayer(
                markers: [
                  // The zones (Main Stage, bars, medical point) are placed for
                  // the festival in Costinești. On the București map they would
                  // sit on random streets around Romexpo, so they are not drawn.
                  if (isCostinestiMap)
                    for (final z in snapshot.zones)
                      Marker(
                        point: deltaToLatLng(z.delta),
                        width: 124,
                        height: 44,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 7, vertical: 3),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.78),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: z.kind == ZoneKind.medical
                                      ? CrowdHopsColors.red
                                      : Colors.white24,
                                ),
                              ),
                              child: Text(
                                z.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: z.kind == ZoneKind.medical
                                    ? CrowdHopsColors.red
                                    : z.kind == ZoneKind.bar
                                        ? CrowdHopsColors.mint
                                        : CrowdHopsColors.amber,
                              ),
                            ),
                          ],
                        ),
                      ),
                  for (final f in friends)
                    Marker(
                      point: deltaToLatLng(f.delta),
                      width: 64,
                      height: 58,
                      child: GestureDetector(
                        onTap: () {
                          setState(() => _selectedId = f.id);
                          _focusOn(deltaToLatLng(f.delta));
                        },
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                gradient: f.isLostPhone
                                    ? null
                                    : _avatarGradient(f.id),
                                color:
                                    f.isLostPhone ? CrowdHopsColors.red : null,
                                border: Border.all(
                                  color: selected?.id == f.id
                                      ? CrowdHopsColors.accent
                                      : Colors.white,
                                  width: 2.5,
                                ),
                              ),
                              alignment: Alignment.center,
                              child: Text(
                                f.name.substring(0, 2).toUpperCase(),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w800,
                                  fontSize: 11,
                                ),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 1),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.78),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                f.name,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  Marker(
                    point: myLatLng,
                    width: 28,
                    height: 28,
                    child: Container(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.white,
                        border: Border.all(
                            color: CrowdHopsColors.accent, width: 3.5),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x88FF0069),
                            blurRadius: 10,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),

        // Top floating Instagram-style Squad Strip
        Positioned(
          top: 8,
          left: 10,
          right: 10,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: BackdropFilter(
              filter: ui.ImageFilter.blur(sigmaX: 16, sigmaY: 16),
              child: Container(
                height: 82,
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                color: Colors.black.withValues(alpha: 0.64),
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    _StoryItem(
                      label: l10n.invite,
                      gradient: const LinearGradient(
                          colors: [Color(0xFF1C1C24), Color(0xFF1C1C24)]),
                      selected: false,
                      onTap: widget.onOpenQr,
                      child: const Icon(Icons.add, color: Colors.white),
                    ),
                    for (final f in friends)
                      _StoryItem(
                        label:
                            '${f.name} · ${distanceMeters(me.delta, f.delta)}m',
                        gradient: _avatarGradient(f.id),
                        selected: selected?.id == f.id,
                        onTap: () {
                          setState(() => _selectedId = f.id);
                          _focusOn(deltaToLatLng(f.delta));
                        },
                        child: Text(
                          f.name.substring(0, 2).toUpperCase(),
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            color: CrowdHopsColors.onAccent,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),

        // Subtle Offline Map badge & OSM attribution
        Positioned(
          left: 12,
          bottom: selected != null ? 148 : 18,
          child: IgnorePointer(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
              decoration: BoxDecoration(
                color: const Color(0xBF0B0C12),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: CrowdHopsColors.mint.withValues(alpha: 0.35),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.offline_pin_rounded,
                    size: 13,
                    color: CrowdHopsColors.mint,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    l10n.t(
                      'Hartă Offline · ${OfflineMapPack.regionName} (© OpenStreetMap)',
                      'Offline Map · ${OfflineMapPack.regionName} (© OpenStreetMap)',
                    ),
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: CrowdHopsColors.mint,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),

        // Zoom In / Zoom Out / Recenter controls (works on phone, trackpad, & mouse)
        Positioned(
          right: 12,
          bottom: selected != null ? 148 : 18,
          child: Column(
            children: [
              _ZoomBtn(icon: Icons.add, onTap: () => _zoomBy(0.8)),
              const SizedBox(height: 6),
              _ZoomBtn(icon: Icons.remove, onTap: () => _zoomBy(-0.8)),
              const SizedBox(height: 6),
              _ZoomBtn(
                icon: Icons.my_location,
                onTap: () => _focusOn(myLatLng, 16.3),
              ),
            ],
          ),
        ),

        // Bottom floating glass friend card
        if (selected != null)
          Positioned(
            left: 12,
            right: 12,
            bottom: 12,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(22),
              child: BackdropFilter(
                filter: ui.ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xD8121216),
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(color: CrowdHopsColors.border),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Row(
                              children: [
                                Container(
                                  width: 40,
                                  height: 40,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    gradient: _avatarGradient(selected.id),
                                  ),
                                  alignment: Alignment.center,
                                  child: Text(
                                    selected.name.substring(0, 2).toUpperCase(),
                                    style: const TextStyle(
                                      color: CrowdHopsColors.onAccent,
                                      fontWeight: FontWeight.w800,
                                      fontSize: 14,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 11),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        selected.name,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w800,
                                            fontSize: 15),
                                      ),
                                      Text(
                                        '${selected.lastBreathNote ?? selected.quickStatus} · ${formatAgeSeconds(selected.lastSeenAt, now, isEn: l10n.isEn)}',
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: CrowdHopsColors.muted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '${distanceMeters(me.delta, selected.delta)} m',
                            style: const TextStyle(
                                fontWeight: FontWeight.w900, fontSize: 18),
                          ),
                        ],
                      ),
                      const SizedBox(height: 11),
                      Row(
                        children: [
                          Expanded(
                            child: Container(
                              decoration: BoxDecoration(
                                gradient: CrowdHopsColors.igGradient,
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.transparent,
                                  shadowColor: Colors.transparent,
                                  foregroundColor: CrowdHopsColors.onAccent,
                                ),
                                onPressed: () =>
                                    widget.onOpenRadarFor(selected.id),
                                icon: const Icon(Icons.explore, size: 16),
                                label: Text(l10n.findFriend),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: CrowdHopsColors.surface2,
                                foregroundColor: Colors.white,
                              ),
                              onPressed: () =>
                                  widget.onOpenChatFor(selected.id),
                              icon: const Icon(Icons.chat_bubble_outline,
                                  size: 15),
                              label: Text(l10n.message),
                            ),
                          ),
                          const SizedBox(width: 8),
                          ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: selected.isLostPhone
                                  ? CrowdHopsColors.red
                                  : CrowdHopsColors.surface2,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 11, vertical: 10),
                              minimumSize: Size.zero,
                            ),
                            onPressed: () =>
                                widget.service.toggleLostPhone(selected.id),
                            icon: const Icon(Icons.smartphone, size: 15),
                            label: Text(
                              selected.isLostPhone
                                  ? l10n.t('Găsit', 'Found')
                                  : l10n.lost,
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _ZoomBtn extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;

  const _ZoomBtn({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xCC121216),
      shape: const CircleBorder(),
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: CrowdHopsColors.border),
          ),
          child: Icon(icon, size: 18, color: Colors.white),
        ),
      ),
    );
  }
}

/// A tap on the map moves this phone's own position. Useful indoors, where
/// GPS has no fix; the next real fix replaces it. Turn it off for a build
/// that must show GPS positions only: `--dart-define=TAP_TO_MOVE=false`.
const bool _tapToMove = bool.fromEnvironment('TAP_TO_MOVE', defaultValue: true);

/// The crowd heatmap is off for now: it is drawn from demo zone data, not
/// from phones. `--dart-define=SHOW_HEATMAP=true` brings it back.
const bool _showCrowdHeatmap = bool.fromEnvironment('SHOW_HEATMAP');

/// Minimum people/BLE peers in a zone before it renders on the heatmap.
/// Prevents 1 friend or tiny groups from lighting up empty map areas.
const int kMinHeatmapZoneDensity = 10;

/// Minimum global KDE peak floor so small crowds right above the threshold
/// render cool blue instead of bright red.
const double kHeatmapPeakFloor = 80.0;

class HeatNode {
  final LatLng pos;
  final GeoDelta4 delta;
  final double rawCrowdWeight;
  final double sigmaMeters;

  const HeatNode(this.pos, this.delta, this.rawCrowdWeight, this.sigmaMeters);
}

/// Builds organic crowd nodes only for zones meeting [kMinHeatmapZoneDensity].
/// Empty zones and tiny groups (e.g. 1 friend) produce zero nodes.
List<HeatNode> buildHeatmapCrowdNodes(
  List<FestivalZone> zones, {
  int minZoneDensity = kMinHeatmapZoneDensity,
}) {
  final nodes = <HeatNode>[];
  void addDelta(int dx, int dy, double w, double sigma) {
    final d = GeoDelta4(dx: dx, dy: dy);
    nodes.add(HeatNode(deltaToLatLng(d), d, w, sigma));
  }

  for (final z in zones) {
    if (z.neighborDensity < minZoneDensity) continue;
    final w = z.neighborDensity.toDouble();
    final dx = z.delta.dx;
    final dy = z.delta.dy;
    addDelta(dx, dy, w * 0.72, 38);
    addDelta(dx - 26, dy - 18, w * 0.45, 34);
    addDelta(dx + 28, dy - 14, w * 0.45, 34);
    addDelta(dx + 10, dy + 22, w * 0.35, 32);
  }
  return nodes;
}

/// Finds the true global peak KDE density across active heatmap nodes so red
/// always means "hottest crowd relative to the entire festival", floored at
/// [kHeatmapPeakFloor] so small groups right above threshold stay cool blue.
double computeHeatmapGlobalPeak(List<HeatNode> nodes) {
  var peak = kHeatmapPeakFloor;
  for (final sample in nodes) {
    var density = 0.0;
    for (final other in nodes) {
      final dx = (sample.delta.dx - other.delta.dx).toDouble();
      final dy = (sample.delta.dy - other.delta.dy).toDouble();
      final d2 = dx * dx + dy * dy;
      final sigma2 = other.sigmaMeters * other.sigmaMeters;
      if (d2 > 9.0 * sigma2) continue;
      density += other.rawCrowdWeight * math.exp(-d2 / (2.0 * sigma2));
    }
    if (density > peak) peak = density;
  }
  return peak;
}

class _GaussianHeatmapLayer extends StatefulWidget {
  final List<FestivalZone> zones;

  const _GaussianHeatmapLayer({required this.zones});

  @override
  State<_GaussianHeatmapLayer> createState() => _GaussianHeatmapLayerState();
}

class _GaussianHeatmapLayerState extends State<_GaussianHeatmapLayer> {
  static const int _gridW = 128;
  static const int _gridH = 168;

  ui.Image? _heatImage;
  String _lastKey = '';
  bool _rendering = false;
  late List<HeatNode> _nodes;
  late double _globalPeakDensity;

  @override
  void initState() {
    super.initState();
    _rebuildNodesAndPeak();
  }

  static bool _zonesDensityChanged(
    List<FestivalZone> a,
    List<FestivalZone> b,
  ) {
    if (identical(a, b)) return false;
    if (a.length != b.length) return true;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id ||
          a[i].neighborDensity != b[i].neighborDensity ||
          a[i].delta != b[i].delta) {
        return true;
      }
    }
    return false;
  }

  @override
  void didUpdateWidget(covariant _GaussianHeatmapLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_zonesDensityChanged(oldWidget.zones, widget.zones)) {
      _rebuildNodesAndPeak();
      _lastKey = '';
    }
  }

  @override
  void dispose() {
    _heatImage?.dispose();
    super.dispose();
  }

  void _rebuildNodesAndPeak() {
    _nodes = buildHeatmapCrowdNodes(widget.zones);
    _globalPeakDensity = computeHeatmapGlobalPeak(_nodes);
    if (_nodes.isEmpty) {
      _heatImage?.dispose();
      _heatImage = null;
    }
  }

  static int _lerpByte(int a, int b, double t) =>
      (a + (b - a) * t).round().clamp(0, 255);

  /// 5-stop Google Maps style thermal LUT: Blue -> Cyan -> Green -> Yellow -> Red
  static void _colorize(double d, Uint8List rgba, int idx) {
    if (d < 0.03) {
      rgba[idx] = 0;
      rgba[idx + 1] = 0;
      rgba[idx + 2] = 0;
      rgba[idx + 3] = 0;
      return;
    }

    int r, g, b;
    if (d < 0.25) {
      final t = (d - 0.03) / 0.22;
      r = _lerpByte(59, 34, t);
      g = _lerpByte(130, 211, t);
      b = _lerpByte(246, 238, t);
    } else if (d < 0.50) {
      final t = (d - 0.25) / 0.25;
      r = _lerpByte(34, 74, t);
      g = _lerpByte(211, 222, t);
      b = _lerpByte(238, 128, t);
    } else if (d < 0.74) {
      final t = (d - 0.50) / 0.24;
      r = _lerpByte(74, 250, t);
      g = _lerpByte(222, 204, t);
      b = _lerpByte(128, 21, t);
    } else {
      final t = ((d - 0.74) / 0.26).clamp(0.0, 1.0);
      r = _lerpByte(250, 239, t);
      g = _lerpByte(204, 52, t);
      b = _lerpByte(21, 52, t);
    }

    final alpha = ((d / 0.30).clamp(0.0, 1.0) * 195).round().clamp(0, 205);
    rgba[idx] = r;
    rgba[idx + 1] = g;
    rgba[idx + 2] = b;
    rgba[idx + 3] = alpha;
  }

  void _scheduleRebuild(MapCamera camera) {
    if (_nodes.isEmpty) return;
    final size = camera.nonRotatedSize;
    if (size.width <= 0 || size.height <= 0) return;

    final key =
        '${camera.center.latitude.toStringAsFixed(5)}_${camera.center.longitude.toStringAsFixed(5)}_${camera.zoom.toStringAsFixed(2)}_${size.width.round()}x${size.height.round()}_${_globalPeakDensity.toStringAsFixed(1)}';
    if (key == _lastKey || _rendering) return;
    _lastKey = key;
    _rendering = true;

    final metersPerPixel = 156543.03392 *
        math.cos(festivalAnchorLat * math.pi / 180.0) /
        math.pow(2.0, camera.zoom);
    final scaleX = _gridW / size.width;
    final scaleY = _gridH / size.height;

    final ptsX = Float64List(_nodes.length);
    final ptsY = Float64List(_nodes.length);
    final inv2SigmaSq = Float64List(_nodes.length);
    final cutoffSq = Float64List(_nodes.length);

    for (var i = 0; i < _nodes.length; i++) {
      final offset = camera.latLngToScreenOffset(_nodes[i].pos);
      ptsX[i] = offset.dx * scaleX;
      ptsY[i] = offset.dy * scaleY;
      final sigmaGrid =
          math.max(2.5, (_nodes[i].sigmaMeters / metersPerPixel) * scaleX);
      inv2SigmaSq[i] = 1.0 / (2.0 * sigmaGrid * sigmaGrid);
      cutoffSq[i] = 9.0 * sigmaGrid * sigmaGrid;
    }

    final invPeak = 1.0 / _globalPeakDensity;
    final rgba = Uint8List(_gridW * _gridH * 4);
    for (var y = 0; y < _gridH; y++) {
      final rowOff = y * _gridW;
      for (var x = 0; x < _gridW; x++) {
        var rawDensity = 0.0;
        for (var i = 0; i < _nodes.length; i++) {
          final dx = x - ptsX[i];
          final dy = y - ptsY[i];
          final d2 = dx * dx + dy * dy;
          if (d2 > cutoffSq[i]) continue;
          rawDensity +=
              _nodes[i].rawCrowdWeight * math.exp(-d2 * inv2SigmaSq[i]);
        }
        final norm = (rawDensity * invPeak).clamp(0.0, 1.0);
        final shaped = norm <= 0.0 ? 0.0 : math.pow(norm, 0.80).toDouble();
        _colorize(shaped, rgba, (rowOff + x) * 4);
      }
    }

    ui.decodeImageFromPixels(
      rgba,
      _gridW,
      _gridH,
      ui.PixelFormat.rgba8888,
      (img) {
        _rendering = false;
        if (!mounted) {
          img.dispose();
          return;
        }
        setState(() {
          _heatImage?.dispose();
          _heatImage = img;
        });
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _scheduleRebuild(camera);
    });

    if (_nodes.isEmpty || _heatImage == null) return const SizedBox.shrink();
    return IgnorePointer(
      child: RawImage(
        image: _heatImage,
        fit: BoxFit.fill,
        width: double.infinity,
        height: double.infinity,
        filterQuality: FilterQuality.high,
      ),
    );
  }
}

class _StoryItem extends StatelessWidget {
  final String label;
  final Gradient gradient;
  final bool selected;
  final VoidCallback onTap;
  final Widget child;

  const _StoryItem({
    required this.label,
    required this.gradient,
    required this.selected,
    required this.onTap,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.only(right: 12),
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.all(2.5),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: selected ? CrowdHopsColors.igGradient : null,
                color: selected ? null : const Color(0x28FFFFFF),
              ),
              child: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: gradient,
                  border: Border.all(color: Colors.black, width: 2.2),
                ),
                alignment: Alignment.center,
                child: child,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              label,
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
            ),
          ],
        ),
      ),
    );
  }
}
