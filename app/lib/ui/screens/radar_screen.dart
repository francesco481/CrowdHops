import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../domain/geo.dart';
import '../../domain/models.dart';
import '../../services/mesh_service.dart';
import '../theme/crowdhops_theme.dart';

class RadarScreen extends StatefulWidget {
  final MeshSnapshot snapshot;
  final MeshService service;

  const RadarScreen({
    super.key,
    required this.snapshot,
    required this.service,
  });

  @override
  State<RadarScreen> createState() => _RadarScreenState();
}

class _RadarScreenState extends State<RadarScreen>
    with SingleTickerProviderStateMixin {
  static const _flashColors = [
    Color(0xFF00F5D4),
    Color(0xFFFF2A85),
    Color(0xFFB8FF00),
  ];

  late final AnimationController _sweepCtrl;
  Timer? _flashTimer;
  String? _selectedFriendId;
  int _flashIdx = 0;
  bool _flashOn = true;

  @override
  void initState() {
    super.initState();
    _sweepCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 4200),
    )..repeat();

    _flashTimer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (!mounted) return;
      final ms = DateTime.now().millisecondsSinceEpoch;
      final next = (ms ~/ 400) % 2 == 0;
      if (next != _flashOn) {
        setState(() => _flashOn = next);
      }
    });
  }

  @override
  void dispose() {
    _sweepCtrl.dispose();
    _flashTimer?.cancel();
    super.dispose();
  }

  void _showQrModal(BuildContext context, LocalUserState me) {
    showModalBottomSheet(
      context: context,
      backgroundColor: CrowdHopsColors.surface,
      builder: (_) => Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Squad Pairing (QR Offline)',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            const Text(
              'Schimb direct de cheie X25519 + AES-256-GCM • 0 servere',
              style: TextStyle(fontSize: 12, color: CrowdHopsColors.muted),
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Icon(Icons.qr_code_2, size: 132, color: Colors.black),
            ),
            const SizedBox(height: 12),
            Text(
              me.squadCode,
              style: const TextStyle(
                color: CrowdHopsColors.neon,
                fontWeight: FontWeight.w800,
                letterSpacing: 2,
              ),
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = widget.snapshot;
    final service = widget.service;
    final me = snapshot.me;
    final friends = snapshot.friends;
    if (friends.isEmpty) return const SizedBox.shrink();

    final target = friends.firstWhere(
      (f) => f.id == _selectedFriendId,
      orElse: () => friends.first,
    );

    final dist = distanceMeters(me.delta, target.delta);
    final absBearing = bearingDegrees(me.delta, target.delta);
    final relAngle = relativeAngleDeg(me.delta, target.delta, me.headingDeg);
    final flashColor = _flashColors[_flashIdx];
    final now = DateTime.now();

    if (me.flashSyncActive) {
      return Container(
        color: _flashOn ? flashColor : Colors.black,
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'FIND ME FLASH • SINCRONIZAT GPS (0 NET)',
              style: TextStyle(
                fontWeight: FontWeight.w800,
                color: _flashOn ? Colors.black : flashColor,
              ),
            ),
            Column(
              children: [
                Text(
                  '$dist m',
                  style: TextStyle(
                    fontSize: 48,
                    fontWeight: FontWeight.w900,
                    color: _flashOn ? Colors.black : flashColor,
                  ),
                ),
                Text(
                  'Ridică telefonul! • ${target.name}',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: _flashOn ? Colors.black : flashColor,
                  ),
                ),
              ],
            ),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.black,
                  foregroundColor: Colors.white,
                  side: const BorderSide(color: Colors.white),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                onPressed: () => service.toggleFindMeFlash(target.id),
                child: const Text('Oprește Find Me Flash'),
              ),
            ),
          ],
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(13),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'RADAR SQUAD (OFFLINE)',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: CrowdHopsColors.muted,
                      ),
                    ),
                    Row(
                      children: [
                        OutlinedButton.icon(
                          onPressed: service.toggleGhostMode,
                          icon: Icon(
                            me.ghostMode
                                ? Icons.visibility_off
                                : Icons.visibility,
                            size: 13,
                          ),
                          label: Text(me.ghostMode ? 'Ghost ON' : 'Vizibil',
                              style: const TextStyle(fontSize: 11)),
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 4),
                            minimumSize: Size.zero,
                          ),
                        ),
                        const SizedBox(width: 6),
                        OutlinedButton.icon(
                          onPressed: () => _showQrModal(context, me),
                          icon: const Icon(Icons.qr_code, size: 13),
                          label: const Text('QR Squad',
                              style: TextStyle(fontSize: 11)),
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 4),
                            minimumSize: Size.zero,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: 224,
                  height: 224,
                  child: AnimatedBuilder(
                    animation: _sweepCtrl,
                    builder: (_, __) => CustomPaint(
                      painter: _RadarPainter(
                        sweepRadians: _sweepCtrl.value * 2 * math.pi,
                        targetAngleRad: relAngle * math.pi / 180.0,
                        arrowColor: target.isLostPhone
                            ? CrowdHopsColors.red
                            : CrowdHopsColors.neon,
                      ),
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              target.name.toUpperCase(),
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: CrowdHopsColors.muted,
                              ),
                            ),
                            Text(
                              '$dist m',
                              style: const TextStyle(
                                fontSize: 40,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                            Text(
                              '${cardinalDirection(absBearing)} (${absBearing.round()}°) • ${target.hops} hop-uri',
                              style: const TextStyle(
                                fontSize: 12,
                                color: CrowdHopsColors.neon,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              '${formatAgeSeconds(target.lastSeenAt, now)} • ${target.rssi} dBm',
                              style: const TextStyle(
                                fontSize: 11,
                                color: CrowdHopsColors.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Busolă telefon: ${me.headingDeg.round()}°',
                      style: const TextStyle(
                          fontSize: 11, color: CrowdHopsColors.muted),
                    ),
                    const Text(
                      'Rotește pentru test',
                      style: TextStyle(
                          fontSize: 11, color: CrowdHopsColors.muted),
                    ),
                  ],
                ),
                Slider(
                  min: 0,
                  max: 359,
                  value: me.headingDeg,
                  activeColor: CrowdHopsColors.neon,
                  onChanged: service.setHeadingDeg,
                ),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: CrowdHopsColors.neon,
                          foregroundColor: Colors.black,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                        onPressed: () => service.toggleFindMeFlash(target.id),
                        icon: const Icon(Icons.auto_awesome, size: 16),
                        label: Text(
                          'Find Me Flash (${dist <= 25 ? 'Aproape!' : 'Sincronizat'})',
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: () => setState(
                          () => _flashIdx = (_flashIdx + 1) % _flashColors.length),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.all(12),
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
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(13),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'SQUAD (3 PRIETENI ÎN MESH)',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: CrowdHopsColors.muted,
                  ),
                ),
                const SizedBox(height: 10),
                for (final f in friends) ...[
                  _FriendTile(
                    friend: f,
                    distanceM: distanceMeters(me.delta, f.delta),
                    selected: f.id == target.id,
                    onSelect: () => setState(() => _selectedFriendId = f.id),
                    onToggleLost: () => service.toggleLostPhone(f.id),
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

class _FriendTile extends StatelessWidget {
  final FriendNode friend;
  final int distanceM;
  final bool selected;
  final VoidCallback onSelect;
  final VoidCallback onToggleLost;

  const _FriendTile({
    required this.friend,
    required this.distanceM,
    required this.selected,
    required this.onSelect,
    required this.onToggleLost,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onSelect,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(11),
        decoration: BoxDecoration(
          color: selected
              ? CrowdHopsColors.neon.withValues(alpha: 0.08)
              : CrowdHopsColors.surface2,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? CrowdHopsColors.neon : CrowdHopsColors.border,
          ),
        ),
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.sensors,
                      size: 15,
                      color: friend.batteryPct <= 15
                          ? CrowdHopsColors.red
                          : CrowdHopsColors.neon,
                    ),
                    const SizedBox(width: 7),
                    Text(
                      friend.name,
                      style: const TextStyle(
                          fontWeight: FontWeight.w800, fontSize: 14),
                    ),
                    if (friend.batteryPct <= 15) ...[
                      const SizedBox(width: 6),
                      Text(
                        '${friend.batteryPct}% Last Breath',
                        style: const TextStyle(
                            color: CrowdHopsColors.red,
                            fontSize: 11,
                            fontWeight: FontWeight.w700),
                      ),
                    ],
                  ],
                ),
                Text(
                  '$distanceM m',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    color: CrowdHopsColors.neon,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    friend.lastBreathNote ?? friend.quickStatus,
                    style: const TextStyle(
                        fontSize: 12, color: CrowdHopsColors.muted),
                  ),
                ),
                OutlinedButton(
                  onPressed: onToggleLost,
                  style: OutlinedButton.styleFrom(
                    backgroundColor: friend.isLostPhone
                        ? CrowdHopsColors.pink
                        : Colors.transparent,
                    foregroundColor: friend.isLostPhone
                        ? Colors.white
                        : CrowdHopsColors.text,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    minimumSize: Size.zero,
                  ),
                  child: Text(
                    friend.isLostPhone ? 'Găsit' : 'AirTag Pierdut',
                    style: const TextStyle(fontSize: 11),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _RadarPainter extends CustomPainter {
  final double sweepRadians;
  final double targetAngleRad;
  final Color arrowColor;

  _RadarPainter({
    required this.sweepRadians,
    required this.targetAngleRad,
    required this.arrowColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2;

    final ringPaint = Paint()
      ..color = CrowdHopsColors.neon.withValues(alpha: 0.28)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    canvas.drawCircle(center, radius, ringPaint);
    canvas.drawCircle(center, radius * 0.66, ringPaint);

    final sweepPaint = Paint()
      ..shader = SweepGradient(
        startAngle: 0,
        endAngle: 1.1,
        colors: [
          CrowdHopsColors.neon.withValues(alpha: 0.25),
          Colors.transparent,
        ],
        transform: GradientRotation(sweepRadians),
      ).createShader(Rect.fromCircle(center: center, radius: radius));
    canvas.drawCircle(center, radius, sweepPaint);

    // Target arrow rotated around center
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
  bool shouldRepaint(covariant _RadarPainter oldDelegate) =>
      oldDelegate.sweepRadians != sweepRadians ||
      oldDelegate.targetAngleRad != targetAngleRad ||
      oldDelegate.arrowColor != arrowColor;
}
