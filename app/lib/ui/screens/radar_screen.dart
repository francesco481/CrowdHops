import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../domain/geo.dart';
import '../../domain/l10n.dart';
import '../../domain/models.dart';
import '../../services/mesh_service.dart';
import '../theme/crowdhops_theme.dart';

class RadarScreen extends StatefulWidget {
  final MeshSnapshot snapshot;
  final MeshService service;
  final String? initialFriendId;

  const RadarScreen({
    super.key,
    required this.snapshot,
    required this.service,
    this.initialFriendId,
  });

  @override
  State<RadarScreen> createState() => _RadarScreenState();
}

class _RadarScreenState extends State<RadarScreen> {
  static const _flashColors = [
    Color(0xFFFF0069),
    Color(0xFFFF7A00),
    Color(0xFF00E5A3),
  ];

  Timer? _flashTimer;
  String? _selectedFriendId;
  String _searchQuery = '';
  int _flashIdx = 0;
  bool _flashOn = true;

  @override
  void initState() {
    super.initState();
    _selectedFriendId = widget.initialFriendId;
    _flashTimer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (!mounted) return;
      final ms = DateTime.now().millisecondsSinceEpoch;
      final next = (ms ~/ 420) % 2 == 0;
      if (next != _flashOn) {
        setState(() => _flashOn = next);
      }
    });
  }

  @override
  void didUpdateWidget(covariant RadarScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialFriendId != null &&
        widget.initialFriendId != oldWidget.initialFriendId) {
      _selectedFriendId = widget.initialFriendId;
    }
  }

  @override
  void dispose() {
    _flashTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = widget.snapshot;
    final service = widget.service;
    final me = snapshot.me;
    final l10n = L10n(me.language);
    final friends = snapshot.friends;
    final targets = <({
      String id,
      String name,
      GeoDelta4 delta,
      DateTime lastSeen,
      bool isAlert,
    })>[
      for (final f in friends)
        (
          id: f.id,
          name: f.name,
          delta: f.delta,
          lastSeen: f.lastSeenAt,
          isAlert: f.isLostPhone,
        ),
    ];
    if (targets.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.explore_outlined,
                    size: 42,
                    color: CrowdHopsColors.muted,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    l10n.t(
                      'Nu ai prieteni conectați încă',
                      'No connected friends yet',
                    ),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    l10n.t(
                      'Scanează codul QR al unui prieten din butonul Invită ca să îl poți găsi pe radar fără internet.',
                      'Scan a friend\'s QR code from Invite to locate them on radar offline.',
                    ),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: CrowdHopsColors.muted,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final q = _searchQuery.trim().toLowerCase();
    final filtered = q.isEmpty
        ? targets
        : targets.where((f) => f.name.toLowerCase().contains(q)).toList();

    final target = filtered.isEmpty
        ? null
        : filtered.firstWhere(
            (f) => f.id == _selectedFriendId,
            orElse: () => filtered.first,
          );

    final flashColor = _flashColors[_flashIdx];
    final now = DateTime.now();

    if (me.flashSyncActive && target != null) {
      final dist = distanceMeters(me.delta, target.delta);
      return Container(
        color: _flashOn ? flashColor : CrowdHopsColors.bg,
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              '${l10n.findMeFlash} · ${target.name}',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: _flashOn ? CrowdHopsColors.bg : flashColor,
              ),
            ),
            Column(
              children: [
                Text(
                  '$dist m',
                  style: TextStyle(
                    fontSize: 52,
                    fontWeight: FontWeight.w900,
                    color: _flashOn ? CrowdHopsColors.bg : flashColor,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  l10n.flashHint,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: _flashOn ? CrowdHopsColors.bg : flashColor,
                  ),
                ),
              ],
            ),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: CrowdHopsColors.bg,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                onPressed: () => service.toggleFindMeFlash(target.id),
                child: Text(l10n.stop),
              ),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      child: Column(
        children: [
          TextField(
            onChanged: (v) => setState(() => _searchQuery = v),
            decoration: InputDecoration(
              hintText: l10n.searchFriendHint,
              prefixIcon: const Icon(Icons.search, size: 18),
              isDense: true,
              filled: true,
              fillColor: CrowdHopsColors.surface2,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 36,
            child: filtered.isEmpty
                ? Center(
                    child: Text(
                      l10n.noFriendFound,
                      style: const TextStyle(
                          fontSize: 12, color: CrowdHopsColors.muted),
                    ),
                  )
                : ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: filtered.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 8),
                    itemBuilder: (_, idx) {
                      final f = filtered[idx];
                      final active = f.id == target?.id;
                      return OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          backgroundColor:
                              active ? Colors.white : CrowdHopsColors.surface2,
                          foregroundColor: active ? Colors.black : Colors.white,
                        ),
                        onPressed: () =>
                            setState(() => _selectedFriendId = f.id),
                        child: Text(
                          '${f.name} · ${distanceMeters(me.delta, f.delta)} m',
                        ),
                      );
                    },
                  ),
          ),
          const SizedBox(height: 10),
          if (target != null)
            Expanded(
              child: Card(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        children: [
                          Text(
                            l10n.lookingFor,
                            style: const TextStyle(
                              fontSize: 13,
                              color: CrowdHopsColors.muted,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            target.name,
                            style: const TextStyle(
                                fontSize: 22, fontWeight: FontWeight.w800),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Builder(
                        builder: (context) {
                          final dist = distanceMeters(me.delta, target.delta);
                          final absBearing =
                              bearingDegrees(me.delta, target.delta);
                          final relAngle = relativeAngleDeg(
                              me.delta, target.delta, me.headingDeg);
                          return SizedBox(
                            width: 190,
                            height: 190,
                            child: CustomPaint(
                              painter: _DialPainter(
                                targetAngleRad: relAngle * math.pi / 180.0,
                                arrowColor: target.isAlert
                                    ? CrowdHopsColors.red
                                    : CrowdHopsColors.instaRose,
                              ),
                              child: Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      '$dist m',
                                      style: const TextStyle(
                                        fontSize: 40,
                                        fontWeight: FontWeight.w900,
                                      ),
                                    ),
                                    Text(
                                      l10n.toward(
                                        cardinalDirection(absBearing,
                                            isEn: l10n.isEn),
                                        formatAgeSeconds(target.lastSeen, now,
                                            isEn: l10n.isEn),
                                      ),
                                      textAlign: TextAlign.center,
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
                          );
                        },
                      ),
                      const SizedBox(height: 12),
                      Column(
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Text(
                                  l10n.yourHeading(me.headingDeg.round()),
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontSize: 12,
                                      color: CrowdHopsColors.muted),
                                ),
                              ),
                              Text(
                                l10n.rotatePhone,
                                style: const TextStyle(
                                    fontSize: 12, color: CrowdHopsColors.muted),
                              ),
                            ],
                          ),
                          Slider(
                            min: 0,
                            max: 359,
                            value: me.headingDeg,
                            activeColor: CrowdHopsColors.instaRose,
                            onChanged: service.setHeadingDeg,
                          ),
                          Row(
                            children: [
                              Expanded(
                                child: ElevatedButton.icon(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: CrowdHopsColors.instaRose,
                                    foregroundColor: Colors.white,
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 13),
                                  ),
                                  onPressed: () =>
                                      service.toggleFindMeFlash(target.id),
                                  icon:
                                      const Icon(Icons.auto_awesome, size: 16),
                                  label: Text(l10n.findMeFlash),
                                ),
                              ),
                              const SizedBox(width: 8),
                              OutlinedButton(
                                onPressed: () => setState(() => _flashIdx =
                                    (_flashIdx + 1) % _flashColors.length),
                                style: OutlinedButton.styleFrom(
                                  padding: const EdgeInsets.all(13),
                                  minimumSize: Size.zero,
                                ),
                                child: Container(
                                  width: 14,
                                  height: 14,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: flashColor,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _DialPainter extends CustomPainter {
  final double targetAngleRad;
  final Color arrowColor;

  _DialPainter({required this.targetAngleRad, required this.arrowColor});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2;

    canvas.drawCircle(
      center,
      radius,
      Paint()..color = arrowColor.withValues(alpha: 0.08),
    );
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = CrowdHopsColors.border
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );

    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(targetAngleRad);
    final path = Path()
      ..moveTo(0, -radius + 10)
      ..lineTo(11, -radius + 32)
      ..lineTo(0, -radius + 26)
      ..lineTo(-11, -radius + 32)
      ..close();
    canvas.drawPath(path, Paint()..color = arrowColor);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _DialPainter oldDelegate) =>
      oldDelegate.targetAngleRad != targetAngleRad ||
      oldDelegate.arrowColor != arrowColor;
}
