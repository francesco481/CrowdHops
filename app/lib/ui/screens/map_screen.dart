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

  List<CircleMarker> _buildHeatmapCircles(List<FestivalZone> zones) {
    final circles = <CircleMarker>[];
    for (final z in zones) {
      final center = deltaToLatLng(z.delta);
      final density = z.neighborDensity;
      if (density >= 160) {
        circles.addAll([
          CircleMarker(
            point: center,
            radius: 105,
            useRadiusInMeter: true,
            color: const Color(0x287638FA),
            borderStrokeWidth: 0,
          ),
          CircleMarker(
            point: center,
            radius: 75,
            useRadiusInMeter: true,
            color: const Color(0x45FF0069),
            borderStrokeWidth: 0,
          ),
          CircleMarker(
            point: center,
            radius: 48,
            useRadiusInMeter: true,
            color: const Color(0x66FF4D00),
            borderStrokeWidth: 0,
          ),
          CircleMarker(
            point: center,
            radius: 24,
            useRadiusInMeter: true,
            color: const Color(0x88FFE600),
            borderStrokeWidth: 0,
          ),
        ]);
      } else if (density >= 90) {
        circles.addAll([
          CircleMarker(
            point: center,
            radius: 85,
            useRadiusInMeter: true,
            color: const Color(0x220EA5E9),
            borderStrokeWidth: 0,
          ),
          CircleMarker(
            point: center,
            radius: 55,
            useRadiusInMeter: true,
            color: const Color(0x408B5CF6),
            borderStrokeWidth: 0,
          ),
          CircleMarker(
            point: center,
            radius: 28,
            useRadiusInMeter: true,
            color: const Color(0x66FF0069),
            borderStrokeWidth: 0,
          ),
        ]);
      } else {
        circles.addAll([
          CircleMarker(
            point: center,
            radius: 58,
            useRadiusInMeter: true,
            color: const Color(0x220EA5E9),
            borderStrokeWidth: 0,
          ),
          CircleMarker(
            point: center,
            radius: 30,
            useRadiusInMeter: true,
            color: const Color(0x4400E5A3),
            borderStrokeWidth: 0,
          ),
        ]);
      }
    }
    return circles;
  }

  void _focusOn(LatLng target) {
    _mapController.move(target, 17.0);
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
        // Real dark street & beach map of Costinesti / Beach, Please!
        Positioned.fill(
          child: FlutterMap(
            mapController: _mapController,
            options: MapOptions(
              initialCenter: const LatLng(festivalAnchorLat, festivalAnchorLng),
              initialZoom: 16.5,
              minZoom: 14.5,
              maxZoom: 19.0,
              backgroundColor: const Color(0xFF0A0A0E),
              onTap: (_, latLng) {
                widget.service.setMyDelta(latLngToDelta(latLng));
              },
            ),
            children: [
              TileLayer(
                urlTemplate:
                    'https://basemaps.cartocdn.com/dark_all/{z}/{x}/{y}.png',
                userAgentPackageName: 'app.crowdhops.festival',
              ),
              if (_showHeatmap)
                CircleLayer(circles: _buildHeatmapCircles(snapshot.zones)),
              MarkerLayer(
                markers: [
                  // Festival stages, bars, medical points
                  for (final z in snapshot.zones)
                    Marker(
                      point: deltaToLatLng(z.delta),
                      width: 118,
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

                  // Friend avatars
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

                  // Local user position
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
                    color: Colors.black.withValues(alpha: 0.62),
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
                        color: Colors.black.withValues(alpha: 0.76),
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
                        color: Colors.black.withValues(alpha: 0.76),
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
                            'Costinești',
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
                        color: Colors.black.withValues(alpha: 0.76),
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
