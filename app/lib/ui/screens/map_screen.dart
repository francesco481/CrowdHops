import 'dart:math' as math;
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
  final VoidCallback onOpenChat;

  const MapScreen({
    super.key,
    required this.snapshot,
    required this.service,
    required this.onOpenQr,
    required this.onOpenRadarFor,
    required this.onOpenChat,
  });

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  String? _selectedId;

  static const double _minX = -310;
  static const double _maxX = 310;
  static const double _minY = -300;
  static const double _maxY = 270;

  static Color _avatarColor(String id) {
    return switch (id) {
      'f-alex' => CrowdHopsColors.bpCoral,
      'f-mara' => const Color(0xFFA855F7),
      'f-vlad' => const Color(0xFF38BDF8),
      _ => CrowdHopsColors.bpCoral,
    };
  }

  static Color _zoneColor(FestivalZone z) {
    return switch (z.kind) {
      ZoneKind.stage => CrowdHopsColors.bpCoral,
      ZoneKind.bar =>
        z.estimatedWaitMin >= 15 ? CrowdHopsColors.bpGold : CrowdHopsColors.mint,
      ZoneKind.medical => CrowdHopsColors.red,
      ZoneKind.lostFound || ZoneKind.gate => CrowdHopsColors.muted,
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

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
      children: [
        SizedBox(
          height: 92,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              _StoryItem(
                label: 'Adaugă',
                sub: 'QR',
                color: CrowdHopsColors.surface2,
                selected: false,
                onTap: widget.onOpenQr,
                child: const Icon(Icons.add, color: Colors.white),
              ),
              for (final f in friends)
                _StoryItem(
                  label: f.name,
                  sub: f.isLostPhone
                      ? 'Pierdut'
                      : '${distanceMeters(me.delta, f.delta)} m',
                  color: _avatarColor(f.id),
                  selected: selected?.id == f.id,
                  subAlert: f.batteryPct <= 15,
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
        const SizedBox(height: 8),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: LayoutBuilder(
              builder: (context, constraints) {
                const mapHeight = 260.0;
                final mapWidth = constraints.maxWidth;
                return GestureDetector(
                  onTapDown: (details) {
                    final relX = details.localPosition.dx / mapWidth;
                    final relY = details.localPosition.dy / mapHeight;
                    final dx = (_minX + relX * (_maxX - _minX)).round();
                    final dy = (_maxY - relY * (_maxY - _minY)).round();
                    widget.service.setMyDelta(GeoDelta4(dx: dx, dy: dy));
                  },
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: SizedBox(
                      width: mapWidth,
                      height: mapHeight,
                      child: CustomPaint(
                        painter: _SocialMapPainter(
                          snapshot: snapshot,
                          selectedFriendId: selected?.id,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        if (selected != null) ...[
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(15),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          CircleAvatar(
                            radius: 19,
                            backgroundColor: _avatarColor(selected.id),
                            child: Text(
                              selected.name.substring(0, 2).toUpperCase(),
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w800,
                                fontSize: 13,
                              ),
                            ),
                          ),
                          const SizedBox(width: 11),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Text(
                                    selected.name,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 15,
                                    ),
                                  ),
                                  if (selected.batteryPct <= 15) ...[
                                    const SizedBox(width: 6),
                                    Text(
                                      '${selected.batteryPct}%',
                                      style: const TextStyle(
                                        color: CrowdHopsColors.red,
                                        fontWeight: FontWeight.w700,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              Text(
                                '${selected.lastBreathNote ?? selected.quickStatus} · ${formatAgeSeconds(selected.lastSeenAt, now)}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: CrowdHopsColors.muted,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            '${distanceMeters(me.delta, selected.delta)} m',
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 16,
                            ),
                          ),
                          const Text(
                            'distanță',
                            style: TextStyle(
                                fontSize: 11, color: CrowdHopsColors.muted),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: CrowdHopsColors.bpCoral,
                            foregroundColor: Colors.white,
                          ),
                          onPressed: () => widget.onOpenRadarFor(selected.id),
                          icon: const Icon(Icons.explore, size: 16),
                          label: const Text('Găsește-l'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: widget.onOpenChat,
                          icon: const Icon(Icons.chat_bubble_outline, size: 15),
                          label: const Text('Mesaj'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          backgroundColor: selected.isLostPhone
                              ? CrowdHopsColors.red
                              : Colors.transparent,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          minimumSize: const Size(42, 40),
                        ),
                        onPressed: () =>
                            widget.service.toggleLostPhone(selected.id),
                        child: const Icon(Icons.smartphone, size: 16),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
        if (freeBar != null) ...[
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Bar fără coadă în apropiere',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: CrowdHopsColors.mint,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${freeBar.name} · ~${freeBar.estimatedWaitMin} min',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  Text(
                    '${distanceMeters(me.delta, freeBar.delta)} m',
                    style: const TextStyle(
                      fontSize: 12,
                      color: CrowdHopsColors.muted,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _StoryItem extends StatelessWidget {
  final String label;
  final String sub;
  final Color color;
  final bool selected;
  final bool subAlert;
  final VoidCallback onTap;
  final Widget child;

  const _StoryItem({
    required this.label,
    required this.sub,
    required this.color,
    required this.selected,
    this.subAlert = false,
    required this.onTap,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.only(right: 14),
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.all(2.5),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color:
                      selected ? CrowdHopsColors.bpCoral : Colors.transparent,
                  width: 2,
                ),
              ),
              child: CircleAvatar(radius: 23, backgroundColor: color, child: child),
            ),
            const SizedBox(height: 4),
            Text(label,
                style:
                    const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
            Text(
              sub,
              style: TextStyle(
                fontSize: 11,
                color: subAlert ? CrowdHopsColors.red : CrowdHopsColors.muted,
                fontWeight: subAlert ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SocialMapPainter extends CustomPainter {
  final MeshSnapshot snapshot;
  final String? selectedFriendId;

  _SocialMapPainter({required this.snapshot, this.selectedFriendId});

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
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xFF101116),
    );

    final seaPath = Path()
      ..moveTo(size.width * 0.86, 0)
      ..quadraticBezierTo(
        size.width * 0.81,
        size.height * 0.5,
        size.width * 0.89,
        size.height,
      )
      ..lineTo(size.width, size.height)
      ..lineTo(size.width, 0)
      ..close();
    canvas.drawPath(seaPath, Paint()..color = const Color(0x2238BDF8));

    for (final z in snapshot.zones) {
      final p = _toCanvas(z.delta, size);
      final color = _MapScreenState._zoneColor(z);
      canvas.drawCircle(
        p,
        z.kind == ZoneKind.stage ? 30 : 18,
        Paint()..color = color.withValues(alpha: 0.12),
      );
      canvas.drawCircle(p, 4.5, Paint()..color = color);
      _drawText(canvas, z.name, p.translate(0, -12),
          const Color(0xD9FAFAFA), 10);
    }

    for (final f in snapshot.friends) {
      final fp = _toCanvas(f.delta, size);
      if (f.id == selectedFriendId) {
        canvas.drawCircle(
          fp,
          16,
          Paint()..color = CrowdHopsColors.bpCoral.withValues(alpha: 0.25),
        );
      }
      canvas.drawCircle(
        fp,
        10.5,
        Paint()
          ..color = f.isLostPhone
              ? CrowdHopsColors.red
              : const Color(0xFF27272A),
      );
      canvas.drawCircle(
        fp,
        10.5,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8,
      );
      _drawText(canvas, f.name.substring(0, 2).toUpperCase(), fp, Colors.white, 8.5);
    }

    final mePos = _toCanvas(snapshot.me.delta, size);
    canvas.save();
    canvas.translate(mePos.dx, mePos.dy);
    canvas.rotate(snapshot.me.headingDeg * math.pi / 180.0);
    final cone = Path()
      ..moveTo(0, -20)
      ..lineTo(9, 0)
      ..lineTo(-9, 0)
      ..close();
    canvas.drawPath(cone, Paint()..color = const Color(0x2EFFFFFF));
    canvas.restore();
    canvas.drawCircle(mePos, 7, Paint()..color = Colors.white);
    canvas.drawCircle(
      mePos,
      7,
      Paint()
        ..color = CrowdHopsColors.bpCoral
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5,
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
  bool shouldRepaint(covariant _SocialMapPainter oldDelegate) => true;
}
