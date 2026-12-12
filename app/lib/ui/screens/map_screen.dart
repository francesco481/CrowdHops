import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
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
  String? _selectedId;
  bool _showHeatmap = true;

  static const double _minX = -310;
  static const double _maxX = 310;
  static const double _minY = -340;
  static const double _maxY = 310;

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

    return Stack(
      children: [
        // Full-bleed Snap Map thermal heatmap canvas
        Positioned.fill(
          child: LayoutBuilder(
            builder: (context, constraints) {
              return GestureDetector(
                onTapDown: (details) {
                  final relX = details.localPosition.dx / constraints.maxWidth;
                  final relY = details.localPosition.dy / constraints.maxHeight;
                  final dx = (_minX + relX * (_maxX - _minX)).round();
                  final dy = (_maxY - relY * (_maxY - _minY)).round();
                  widget.service.setMyDelta(GeoDelta4(dx: dx, dy: dy));
                },
                child: CustomPaint(
                  painter: _HeatmapPainter(
                    snapshot: snapshot,
                    selectedFriendId: selected?.id,
                    showHeatmap: _showHeatmap,
                  ),
                ),
              );
            },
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
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    color: Colors.black.withValues(alpha: 0.56),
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
                            label: '${f.name} · ${distanceMeters(me.delta, f.delta)}m',
                            gradient: _avatarGradient(f.id),
                            selected: selected?.id == f.id,
                            onTap: () => setState(() => _selectedId = f.id),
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
                        color: Colors.black.withValues(alpha: 0.72),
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
                  if (freeBar != null)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 11, vertical: 6),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.72),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                            color: CrowdHopsColors.mint.withValues(alpha: 0.35)),
                      ),
                      child: Text(
                        '${freeBar.name} · ~${freeBar.estimatedWaitMin} min',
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
                    color: const Color(0xD1121216),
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

class _HeatmapPainter extends CustomPainter {
  final MeshSnapshot snapshot;
  final String? selectedFriendId;
  final bool showHeatmap;

  _HeatmapPainter({
    required this.snapshot,
    this.selectedFriendId,
    required this.showHeatmap,
  });

  Offset _toCanvas(GeoDelta4 delta, Size size) {
    final x = ((delta.dx - _MapScreenState._minX) /
            (_MapScreenState._maxX - _MapScreenState._minX)) *
        size.width;
    final y = ((_MapScreenState._maxY - delta.dy) /
            (_MapScreenState._maxY - _MapScreenState._minY)) *
        size.height;
    return Offset(x, y);
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF09090F));

    // Walkways
    final pathPaint = Paint()
      ..color = const Color(0xFF191A24)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 12
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      _toCanvas(const GeoDelta4(dx: -260, dy: -260), size),
      _toCanvas(const GeoDelta4(dx: 0, dy: 210), size),
      pathPaint,
    );
    canvas.drawLine(
      _toCanvas(const GeoDelta4(dx: -240, dy: 80), size),
      _toCanvas(const GeoDelta4(dx: 230, dy: -130), size),
      pathPaint,
    );

    // Black Sea shoreline
    final seaPath = Path()
      ..moveTo(size.width * 0.84, 0)
      ..quadraticBezierTo(
        size.width * 0.78,
        size.height * 0.45,
        size.width * 0.88,
        size.height,
      )
      ..lineTo(size.width, size.height)
      ..lineTo(size.width, 0)
      ..close();
    canvas.drawPath(seaPath, Paint()..color = const Color(0xE0071120));

    // Thermal Heatmap Blobs
    if (showHeatmap) {
      for (final z in snapshot.zones) {
        final p = _toCanvas(z.delta, size);
        final r = math.max(48.0, math.min(115.0, z.neighborDensity * 0.48));
        final colors = z.neighborDensity >= 160
            ? [
                const Color(0xEAFFE600),
                const Color(0xCCFF4D00),
                const Color(0x88FF0069),
                const Color(0x007638FA),
              ]
            : z.neighborDensity >= 90
                ? [
                    const Color(0xB8FF0069),
                    const Color(0x778B5CF6),
                    const Color(0x000EA5E9),
                  ]
                : [
                    const Color(0x8800E5A3),
                    const Color(0x440EA5E9),
                    const Color(0x000EA5E9),
                  ];
        final stops = colors.length == 4
            ? const [0.0, 0.3, 0.62, 1.0]
            : const [0.0, 0.5, 1.0];

        canvas.drawCircle(
          p,
          r,
          Paint()
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 22)
            ..shader = ui.Gradient.radial(p, r, colors, stops),
        );
      }
    }

    // Venues
    for (final z in snapshot.zones) {
      final p = _toCanvas(z.delta, size);
      canvas.drawCircle(
        p,
        4,
        Paint()
          ..color = z.kind == ZoneKind.medical ? CrowdHopsColors.red : Colors.white,
      );
      _drawText(canvas, z.name, p.translate(0, -14), Colors.white, 9.5);
    }

    // Friends
    for (final f in snapshot.friends) {
      final fp = _toCanvas(f.delta, size);
      if (f.id == selectedFriendId) {
        canvas.drawCircle(
          fp,
          20,
          Paint()..color = CrowdHopsColors.instaRose.withValues(alpha: 0.25),
        );
      }
      canvas.drawCircle(
        fp,
        13,
        Paint()
          ..color = f.isLostPhone ? CrowdHopsColors.red : const Color(0xFF18181F),
      );
      canvas.drawCircle(
        fp,
        13,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.2,
      );
      _drawText(canvas, f.name.substring(0, 2).toUpperCase(), fp, Colors.white, 9.5);
    }

    final mePos = _toCanvas(snapshot.me.delta, size);
    canvas.save();
    canvas.translate(mePos.dx, mePos.dy);
    canvas.rotate(snapshot.me.headingDeg * math.pi / 180.0);
    final cone = Path()
      ..moveTo(0, -24)
      ..lineTo(10, 0)
      ..lineTo(-10, 0)
      ..close();
    canvas.drawPath(cone, Paint()..color = const Color(0x38FFFFFF));
    canvas.restore();
    canvas.drawCircle(mePos, 8.5, Paint()..color = Colors.white);
    canvas.drawCircle(
      mePos,
      8.5,
      Paint()
        ..color = CrowdHopsColors.instaRose
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );
  }

  void _drawText(
      Canvas canvas, String text, Offset center, Color color, double size) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(color: color, fontSize: size, fontWeight: FontWeight.w700),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(center.dx - tp.width / 2, center.dy - tp.height / 2));
  }

  @override
  bool shouldRepaint(covariant _HeatmapPainter oldDelegate) => true;
}
