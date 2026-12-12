import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import '../../domain/geo.dart';
import '../../domain/models.dart';
import '../../services/mesh_service.dart';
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
  bool _showHeatmap = true;

  // Invert (~88%) + HueRotate(180deg) keeps Black Sea navy blue and land dark charcoal
  static const ColorFilter _osmDarkFilter = ColorFilter.matrix(<double>[
    0.505, -1.258, -0.127, 0, 224,
    -0.375, -0.378, -0.127, 0, 224,
    -0.375, -1.258, 0.753, 0, 224,
    0, 0, 0, 1, 0,
  ]);

  static Gradient _avatarGradient(String id) {
    return switch (id) {
      'f-alex' => const LinearGradient(
          colors: [CrowdHopsColors.sunsetOrange, CrowdHopsColors.instaRose]),
      'f-mara' => const LinearGradient(
          colors: [Color(0xFFEC4899), CrowdHopsColors.electricViolet]),
      'f-vlad' =>
        const LinearGradient(colors: [CrowdHopsColors.mint, Color(0xFF0EA5E9)]),
      _ => CrowdHopsColors.igGradient,
    };
  }

  void _focusOn(LatLng target) {
    _mapController.move(target, 16.8);
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = widget.snapshot;
    final me = snapshot.me;
    final friends = snapshot.friends;
    final selected = friends.isEmpty
        ? null
        : friends.firstWhere(
            (f) => f.id == _selectedId,
            orElse: () => friends.first,
          );
    final bars = snapshot.zones
        .where((z) => z.kind == ZoneKind.bar)
        .toList()
      ..sort((a, b) => a.estimatedWaitMin.compareTo(b.estimatedWaitMin));
    final freeBar = bars.isNotEmpty ? bars.first : null;
    final now = DateTime.now();
    final myLatLng = deltaToLatLng(me.delta);

    return Stack(
      children: [
        // 100% Free OpenStreetMap tiles (zero API key) + Dark Mode filter + Gaussian KDE Heatmap
        Positioned.fill(
          child: FlutterMap(
            mapController: _mapController,
            options: MapOptions(
              initialCenter: const LatLng(festivalAnchorLat, festivalAnchorLng),
              initialZoom: 16.3,
              minZoom: 14.0,
              maxZoom: 18.8,
              backgroundColor: const Color(0xFF0D0F14),
              onTap: (_, latLng) {
                widget.service.setMyDelta(latLngToDelta(latLng));
              },
            ),
            children: [
              TileLayer(
                urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                userAgentPackageName: 'app.crowdhops.festival',
                tileBuilder: (context, tileWidget, tile) => ColorFiltered(
                  colorFilter: _osmDarkFilter,
                  child: tileWidget,
                ),
              ),
              if (_showHeatmap) _GaussianHeatmapLayer(zones: snapshot.zones),
              MarkerLayer(
                markers: [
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
                                      : CrowdHopsColors.sunsetOrange,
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
                                color: f.isLostPhone ? CrowdHopsColors.red : null,
                                border: Border.all(
                                  color: selected?.id == f.id
                                      ? CrowdHopsColors.instaRose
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
                            color: CrowdHopsColors.instaRose, width: 3.5),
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

        // Top floating Instagram-style Squad Strip + Heatmap pills
        Positioned(
          top: 8,
          left: 10,
          right: 10,
          child: Column(
            children: [
              ClipRRect(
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
                          label: 'Invită',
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
                                color: Colors.white,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  GestureDetector(
                    onTap: () => setState(() => _showHeatmap = !_showHeatmap),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 11, vertical: 6),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.78),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: CrowdHopsColors.border),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.local_fire_department,
                            size: 14,
                            color: _showHeatmap
                                ? CrowdHopsColors.sunsetOrange
                                : CrowdHopsColors.muted,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            _showHeatmap ? 'Heatmap: Live' : 'Heatmap: OFF',
                            style: const TextStyle(
                                fontSize: 11.5, fontWeight: FontWeight.w700),
                          ),
                        ],
                      ),
                    ),
                  ),
                  GestureDetector(
                    onTap: () => _focusOn(myLatLng),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 11, vertical: 6),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.78),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: CrowdHopsColors.border),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.my_location,
                              size: 13, color: Colors.white),
                          SizedBox(width: 4),
                          Text(
                            'Beach, Please!',
                            style: TextStyle(
                                fontSize: 11.5, fontWeight: FontWeight.w700),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (freeBar != null)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 11, vertical: 6),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.78),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                            color: CrowdHopsColors.mint.withValues(alpha: 0.35)),
                      ),
                      child: Text(
                        '${freeBar.name} · ~${freeBar.estimatedWaitMin}m',
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: CrowdHopsColors.mint,
                        ),
                      ),
                    ),
                ],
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
                                      color: Colors.white,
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
                                        '${selected.lastBreathNote ?? selected.quickStatus} · ${formatAgeSeconds(selected.lastSeenAt, now)}',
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
                                  foregroundColor: Colors.white,
                                ),
                                onPressed: () =>
                                    widget.onOpenRadarFor(selected.id),
                                icon: const Icon(Icons.explore, size: 16),
                                label: const Text('Găsește-l'),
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
                              label: const Text('Mesaj'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          IconButton(
                            style: IconButton.styleFrom(
                              backgroundColor: selected.isLostPhone
                                  ? CrowdHopsColors.red
                                  : CrowdHopsColors.surface2,
                              foregroundColor: Colors.white,
                            ),
                            onPressed: () =>
                                widget.service.toggleLostPhone(selected.id),
                            icon: const Icon(Icons.smartphone, size: 17),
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

class _HeatNode {
  final LatLng pos;
  final double weight;
  final double sigmaMeters;

  const _HeatNode(this.pos, this.weight, this.sigmaMeters);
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
  late final List<_HeatNode> _nodes;

  @override
  void initState() {
    super.initState();
    _nodes = _buildOrganicCrowdNodes(widget.zones);
  }

  @override
  void didUpdateWidget(covariant _GaussianHeatmapLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.zones != widget.zones) {
      _nodes = _buildOrganicCrowdNodes(widget.zones);
      _lastKey = '';
    }
  }

  @override
  void dispose() {
    _heatImage?.dispose();
    super.dispose();
  }

  /// Creates organic overlapping crowd clusters around stages, walkways, and bars
  /// so the KDE produces continuous thermal clouds instead of concentric rings.
  static List<_HeatNode> _buildOrganicCrowdNodes(List<FestivalZone> zones) {
    final nodes = <_HeatNode>[];
    for (final z in zones) {
      final baseW = (z.neighborDensity / 190.0).clamp(0.22, 1.05);
      final dx = z.delta.dx;
      final dy = z.delta.dy;
      if (z.neighborDensity >= 150) {
        nodes.add(_HeatNode(deltaToLatLng(GeoDelta4(dx: dx, dy: dy)), baseW * 0.85, 36));
        nodes.add(_HeatNode(deltaToLatLng(GeoDelta4(dx: dx - 28, dy: dy - 20)), baseW * 0.65, 32));
        nodes.add(_HeatNode(deltaToLatLng(GeoDelta4(dx: dx + 30, dy: dy - 16)), baseW * 0.65, 32));
        nodes.add(_HeatNode(deltaToLatLng(GeoDelta4(dx: dx + 12, dy: dy + 22)), baseW * 0.50, 30));
      } else if (z.neighborDensity >= 80) {
        nodes.add(_HeatNode(deltaToLatLng(GeoDelta4(dx: dx, dy: dy)), baseW * 0.78, 34));
        nodes.add(_HeatNode(deltaToLatLng(GeoDelta4(dx: dx + 26, dy: dy - 14)), baseW * 0.55, 30));
        nodes.add(_HeatNode(deltaToLatLng(GeoDelta4(dx: dx - 20, dy: dy + 14)), baseW * 0.45, 28));
      } else {
        nodes.add(_HeatNode(deltaToLatLng(GeoDelta4(dx: dx, dy: dy)), baseW * 0.55, 28));
      }
    }
    // Organic crowd flow corridors bridging Main Stage <-> Bar #1 <-> Essence <-> Entrance
    nodes.add(_HeatNode(deltaToLatLng(const GeoDelta4(dx: -55, dy: -25)), 0.54, 36));
    nodes.add(_HeatNode(deltaToLatLng(const GeoDelta4(dx: -5, dy: 95)), 0.44, 34));
    nodes.add(_HeatNode(deltaToLatLng(const GeoDelta4(dx: 120, dy: -5)), 0.36, 34));
    nodes.add(_HeatNode(deltaToLatLng(const GeoDelta4(dx: -95, dy: 30)), 0.30, 32));
    return nodes;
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
    final size = camera.nonRotatedSize;
    if (size.width <= 0 || size.height <= 0) return;

    final key =
        '${camera.center.latitude.toStringAsFixed(5)}_${camera.center.longitude.toStringAsFixed(5)}_${camera.zoom.toStringAsFixed(2)}_${size.width.round()}x${size.height.round()}';
    if (key == _lastKey || _rendering) return;
    _lastKey = key;
    _rendering = true;

    final metersPerPixel =
        156543.03392 * math.cos(festivalAnchorLat * math.pi / 180.0) /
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
          math.max(3.0, (_nodes[i].sigmaMeters / metersPerPixel) * scaleX);
      inv2SigmaSq[i] = 1.0 / (2.0 * sigmaGrid * sigmaGrid);
      cutoffSq[i] = 9.0 * sigmaGrid * sigmaGrid;
    }

    final rgba = Uint8List(_gridW * _gridH * 4);
    for (var y = 0; y < _gridH; y++) {
      final rowOff = y * _gridW;
      for (var x = 0; x < _gridW; x++) {
        var density = 0.0;
        for (var i = 0; i < _nodes.length; i++) {
          final dx = x - ptsX[i];
          final dy = y - ptsY[i];
          final d2 = dx * dx + dy * dy;
          if (d2 > cutoffSq[i]) continue;
          density += _nodes[i].weight * math.exp(-d2 * inv2SigmaSq[i]);
        }
        if (density > 1.0) density = 1.0;
        _colorize(density, rgba, (rowOff + x) * 4);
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

    if (_heatImage == null) return const SizedBox.shrink();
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
