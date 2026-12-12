import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../domain/geo.dart';
import '../../domain/models.dart';
import '../../services/mesh_service.dart';
import '../theme/crowdhops_theme.dart';

class MapScreen extends StatelessWidget {
  final MeshSnapshot snapshot;
  final MeshService service;

  const MapScreen({
    super.key,
    required this.snapshot,
    required this.service,
  });

  static const double _minX = -320;
  static const double _maxX = 320;
  static const double _minY = -310;
  static const double _maxY = 280;

  static Color _zoneColor(FestivalZone z) {
    switch (z.kind) {
      case ZoneKind.stage:
        return CrowdHopsColors.pink;
      case ZoneKind.bar:
        return z.estimatedWaitMin >= 15
            ? CrowdHopsColors.amber
            : CrowdHopsColors.neon;
      case ZoneKind.medical:
        return CrowdHopsColors.red;
      case ZoneKind.lostFound:
      case ZoneKind.gate:
        return CrowdHopsColors.muted;
    }
  }

  @override
  Widget build(BuildContext context) {
    final me = snapshot.me;
    final zones = snapshot.zones;
    final bars = zones.where((z) => z.kind == ZoneKind.bar).toList()
      ..sort((a, b) => a.estimatedWaitMin.compareTo(b.estimatedWaitMin));
    final recommendedBar = bars.isNotEmpty ? bars.first : null;

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(13),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'HARTĂ OFFLINE COSTINEȘTI (0 NET)',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: CrowdHopsColors.muted,
                      ),
                    ),
                    Text(
                      'Tap pentru a te muta',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: CrowdHopsColors.neon,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                LayoutBuilder(
                  builder: (context, constraints) {
                    const mapHeight = 260.0;
                    final mapWidth = constraints.maxWidth;
                    return GestureDetector(
                      onTapDown: (details) {
                        final relX = details.localPosition.dx / mapWidth;
                        final relY = details.localPosition.dy / mapHeight;
                        final dx = (_minX + relX * (_maxX - _minX)).round();
                        final dy = (_maxY - relY * (_maxY - _minY)).round();
                        service.setMyDelta(GeoDelta4(dx: dx, dy: dy));
                      },
                      child: Container(
                        width: mapWidth,
                        height: mapHeight,
                        decoration: BoxDecoration(
                          color: const Color(0xFF05080D),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: CrowdHopsColors.border),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: CustomPaint(
                            painter: _OfflineMapPainter(snapshot: snapshot),
                          ),
                        ),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Cercuri punctate = Anchor Beacons',
                      style:
                          TextStyle(fontSize: 11, color: CrowdHopsColors.muted),
                    ),
                    Text(
                      'Tu: (${me.delta.dx}m, ${me.delta.dy}m)',
                      style: const TextStyle(
                          fontSize: 11, color: CrowdHopsColors.muted),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        if (recommendedBar != null) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(13),
            decoration: BoxDecoration(
              color: CrowdHopsColors.neon.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                  color: CrowdHopsColors.neon.withValues(alpha: 0.45)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'RECOMANDARE BAR LIBER (PASIV BLE)',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: CrowdHopsColors.neon,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${recommendedBar.name} — ~${recommendedBar.estimatedWaitMin} min',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
                Text(
                  '${distanceMeters(me.delta, recommendedBar.delta)} m',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    color: CrowdHopsColors.neon,
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(13),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'VIBE PULSE & COZI LIVE (OFFLINE)',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: CrowdHopsColors.muted,
                  ),
                ),
                const SizedBox(height: 10),
                for (final z in zones) ...[
                  Container(
                    padding: const EdgeInsets.all(11),
                    decoration: BoxDecoration(
                      color: CrowdHopsColors.surface2,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: CrowdHopsColors.border),
                    ),
                    child: Column(
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Row(
                              children: [
                                Icon(Icons.place,
                                    size: 14, color: _zoneColor(z)),
                                const SizedBox(width: 6),
                                Text(
                                  z.name,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w800, fontSize: 13),
                                ),
                              ],
                            ),
                            Text(
                              '${distanceMeters(me.delta, z.delta)} m',
                              style: const TextStyle(
                                fontSize: 12,
                                color: CrowdHopsColors.muted,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              '${z.neighborDensity} vecini BLE${z.kind == ZoneKind.bar ? ' • coadă ~${z.estimatedWaitMin}m' : ''}',
                              style: const TextStyle(
                                fontSize: 12,
                                color: CrowdHopsColors.muted,
                              ),
                            ),
                            Row(
                              children: [
                                OutlinedButton(
                                  onPressed: () =>
                                      service.reportZoneVibe(z.id, isHype: true),
                                  style: OutlinedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 4),
                                    minimumSize: Size.zero,
                                  ),
                                  child: Text('🔥 ${z.hypeVotes}',
                                      style: const TextStyle(fontSize: 11)),
                                ),
                                const SizedBox(width: 6),
                                OutlinedButton(
                                  onPressed: () => service.reportZoneVibe(
                                      z.id,
                                      isHype: false),
                                  style: OutlinedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 4),
                                    minimumSize: Size.zero,
                                  ),
                                  child: Text('🚧 ${z.crowdedVotes}',
                                      style: const TextStyle(fontSize: 11)),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _OfflineMapPainter extends CustomPainter {
  final MeshSnapshot snapshot;

  _OfflineMapPainter({required this.snapshot});

  static const double _minX = -320;
  static const double _maxX = 320;
  static const double _minY = -310;
  static const double _maxY = 280;

  Offset _toCanvas(GeoDelta4 delta, Size size) {
    final x = ((delta.dx - _minX) / (_maxX - _minX)) * size.width;
    final y = ((_maxY - delta.dy) / (_maxY - _minY)) * size.height;
    return Offset(x, y);
  }

  @override
  void paint(Canvas canvas, Size size) {
    // Sea shoreline strip on east side
    final seaPaint = Paint()..color = const Color(0x240091FF);
    final seaPath = Path()
      ..moveTo(size.width * 0.84, 0)
      ..quadraticBezierTo(
        size.width * 0.78,
        size.height * 0.5,
        size.width * 0.87,
        size.height,
      )
      ..lineTo(size.width, size.height)
      ..lineTo(size.width, 0)
      ..close();
    canvas.drawPath(seaPath, seaPaint);

    // Metric grid lines
    final gridPaint = Paint()
      ..color = CrowdHopsColors.muted.withValues(alpha: 0.16)
      ..strokeWidth = 1;
    for (final v in [-200, -100, 0, 100, 200]) {
      final gx = ((v - _minX) / (_maxX - _minX)) * size.width;
      final gy = ((_maxY - v) / (_maxY - _minY)) * size.height;
      canvas.drawLine(Offset(gx, 0), Offset(gx, size.height), gridPaint);
      canvas.drawLine(Offset(0, gy), Offset(size.width, gy), gridPaint);
    }

    // Zones + crowd halos + anchor rings
    for (final z in snapshot.zones) {
      final p = _toCanvas(z.delta, size);
      final color = MapScreen._zoneColor(z);
      final haloR = math.max(18.0, math.min(54.0, z.neighborDensity * 0.22));
      canvas.drawCircle(p, haloR, Paint()..color = color.withValues(alpha: 0.14));
      if (z.hasAnchorBeacon) {
        canvas.drawCircle(
          p,
          12,
          Paint()
            ..color = color.withValues(alpha: 0.5)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1,
        );
      }
      canvas.drawCircle(p, 5.5, Paint()..color = color);
      _drawLabel(canvas, z.name, p.translate(0, -14), CrowdHopsColors.text);
    }

    // Friends
    for (final f in snapshot.friends) {
      final fp = _toCanvas(f.delta, size);
      final c = f.isLostPhone ? CrowdHopsColors.red : CrowdHopsColors.neon;
      canvas.drawCircle(fp, 6, Paint()..color = c);
      _drawLabel(canvas, f.name, fp.translate(0, 12), c);
    }

    // Local user position + heading cone
    final mePos = _toCanvas(snapshot.me.delta, size);
    canvas.save();
    canvas.translate(mePos.dx, mePos.dy);
    canvas.rotate(snapshot.me.headingDeg * math.pi / 180.0);
    final cone = Path()
      ..moveTo(0, -20)
      ..lineTo(10, 0)
      ..lineTo(-10, 0)
      ..close();
    canvas.drawPath(
      cone,
      Paint()..color = CrowdHopsColors.neon.withValues(alpha: 0.30),
    );
    canvas.restore();
    canvas.drawCircle(mePos, 7, Paint()..color = Colors.white);
    canvas.drawCircle(
      mePos,
      7,
      Paint()
        ..color = CrowdHopsColors.neon
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5,
    );
  }

  void _drawLabel(Canvas canvas, String text, Offset center, Color color) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: 10,
          fontWeight: FontWeight.w700,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(center.dx - tp.width / 2, center.dy - tp.height / 2));
  }

  @override
  bool shouldRepaint(covariant _OfflineMapPainter oldDelegate) => true;
}
