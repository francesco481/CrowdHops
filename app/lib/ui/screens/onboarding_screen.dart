import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../../domain/l10n.dart';
import '../../domain/models.dart';
import '../../services/local_push_bridge.dart';
import '../../services/mesh_service.dart';
import '../theme/crowdhops_theme.dart';
import '../widgets/micro_interactions.dart';

/// Mandatory first-run screen shown right after app installation so the user
/// sets their real first name and last name before connecting with friends.
///
/// Styled after the landing page (landing/index.html): white page, the
/// hop-dots logo, and the dark crowd hero with the white card at its foot.
class OnboardingScreen extends StatefulWidget {
  final MeshService service;

  const OnboardingScreen({super.key, required this.service});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen>
    with SingleTickerProviderStateMixin {
  final TextEditingController _firstCtrl = TextEditingController();
  final TextEditingController _lastCtrl = TextEditingController();
  late final AnimationController _hop = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3200),
  );
  String? _error;
  int _shakeTrigger = 0;
  bool _submitting = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.of(context).disableAnimations) {
      _hop
        ..stop()
        ..value = 0.62;
    } else if (!_hop.isAnimating) {
      _hop.repeat();
    }
  }

  @override
  void dispose() {
    _hop.dispose();
    _firstCtrl.dispose();
    _lastCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit(L10n l10n) async {
    if (_submitting) return;
    final first = _firstCtrl.text.trim();
    final last = _lastCtrl.text.trim();
    if (first.isEmpty || last.isEmpty) {
      setState(() {
        _shakeTrigger++;
        _error = l10n.onboardingNameRequired;
      });
      return;
    }
    setState(() => _error = null);
    _submitting = true;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS &&
        widget.service.snapshot.me.notificationsEnabled) {
      await LocalPushBridge.requestPermission();
      if (!mounted) return;
    }
    widget.service.completeOnboarding(firstName: first, lastName: last);
    _submitting = false;
  }

  @override
  Widget build(BuildContext context) {
    final me = widget.service.snapshot.me;
    final l10n = L10n(me.language);

    return Theme(
      data: _lightTheme(Theme.of(context)),
      child: Scaffold(
        backgroundColor: Colors.white,
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(10, 0, 10, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _header(me),
                    _hero(l10n),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 18, 12, 0),
                      child: Text(
                        l10n.onboardingNote,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 14,
                          color: Color(0xFF5C5666),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _header(LocalUserState me) {
    return SizedBox(
      height: 58,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          children: [
            const CustomPaint(size: Size(44, 24), painter: _HopsLogoPainter()),
            const SizedBox(width: 9),
            const Text(
              'CrowdHops',
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w800,
                color: CrowdHopsColors.ink,
                height: 1,
              ),
            ),
            const Spacer(),
            _LangPill(
              label: 'RO',
              selected: me.language == AppLanguage.ro,
              onTap: () => widget.service.setLanguage(AppLanguage.ro),
            ),
            const SizedBox(width: 6),
            _LangPill(
              label: 'EN',
              selected: me.language == AppLanguage.en,
              onTap: () => widget.service.setLanguage(AppLanguage.en),
            ),
          ],
        ),
      ),
    );
  }

  Widget _hero(L10n l10n) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(32),
      child: Stack(
        children: [
          Positioned.fill(
            child: RepaintBoundary(
              child: CustomPaint(painter: _CrowdPainter(_hop)),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 30, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 20),
                  child: Text(
                    l10n.onboardingHeadline.toUpperCase(),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 32,
                      fontWeight: FontWeight.w700,
                      height: 1.14,
                      letterSpacing: -0.96,
                    ),
                  ),
                ),
                const SizedBox(height: 200),
                ErrorShake(
                  errorText: _error,
                  shakeTrigger: _shakeTrigger,
                  child: _card(l10n),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _card(L10n l10n) {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(26),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const CustomPaint(
                size: Size(52, 52),
                painter: _RadarBadgePainter(),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  l10n.onboardingTitle,
                  style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.7,
                    height: 1.1,
                    color: CrowdHopsColors.ink,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            l10n.onboardingSub,
            style: const TextStyle(
              fontSize: 15,
              height: 1.45,
              color: Color(0xFF4D4657),
            ),
          ),
          const SizedBox(height: 18),
          _field(
            label: l10n.firstName,
            controller: _firstCtrl,
            action: TextInputAction.next,
          ),
          const SizedBox(height: 14),
          _field(
            label: l10n.lastName,
            controller: _lastCtrl,
            action: TextInputAction.done,
            onSubmitted: () => _submit(l10n),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(
              _error!,
              style: const TextStyle(
                color: Color(0xFFC0144F),
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          const SizedBox(height: 18),
          FilledButton(
            onPressed: () => _submit(l10n),
            child: Text(l10n.continueBtn),
          ),
        ],
      ),
    );
  }

  Widget _field({
    required String label,
    required TextEditingController controller,
    required TextInputAction action,
    VoidCallback? onSubmitted,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontWeight: FontWeight.w600,
            fontSize: 15,
            color: CrowdHopsColors.ink,
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          textCapitalization: TextCapitalization.words,
          textInputAction: action,
          style: const TextStyle(fontSize: 18, color: CrowdHopsColors.ink),
          onSubmitted: onSubmitted == null ? null : (_) => onSubmitted(),
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
        ),
      ],
    );
  }

  /// The landing page is light: white page, ink text, pink pill buttons with
  /// an ink outline, white inputs with an ink border.
  static ThemeData _lightTheme(ThemeData base) {
    const ink = CrowdHopsColors.ink;
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(color: ink),
    );
    return base.copyWith(
      brightness: Brightness.light,
      colorScheme: base.colorScheme.copyWith(
        brightness: Brightness.light,
        primary: ink,
        onPrimary: Colors.white,
        surface: Colors.white,
        onSurface: ink,
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: ink,
        selectionColor: CrowdHopsColors.flare.withValues(alpha: 0.5),
        selectionHandleColor: CrowdHopsColors.flareHot,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.white,
        isDense: true,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        border: border,
        enabledBorder: border,
        focusedBorder: border.copyWith(
          borderSide: const BorderSide(color: ink, width: 3),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: CrowdHopsColors.flare,
          foregroundColor: ink,
          minimumSize: const Size(64, 50),
          shape: const StadiumBorder(side: BorderSide(color: ink)),
          textStyle: const TextStyle(
            fontFamily: 'InterTight',
            fontSize: 16,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _LangPill extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _LangPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      selected: selected,
      button: true,
      child: OutlinedButton(
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
          backgroundColor: selected ? CrowdHopsColors.flare : Colors.white,
          foregroundColor:
              selected ? CrowdHopsColors.ink : const Color(0xFF5C5666),
          side: BorderSide(
            color: selected ? CrowdHopsColors.ink : const Color(0xFFDDD6E2),
          ),
          shape: const StadiumBorder(),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          minimumSize: const Size(48, 40),
        ),
        child: Text(
          label,
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
        ),
      ),
    );
  }
}

/// The landing logo: three ink phones linked by pink hops.
class _HopsLogoPainter extends CustomPainter {
  const _HopsLogoPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 44, size.height / 24);
    final arc = Path()
      ..moveTo(5, 19)
      ..quadraticBezierTo(13, 1, 22, 19)
      ..quadraticBezierTo(31, 1, 39, 19);
    canvas.drawPath(
      arc,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = CrowdHopsColors.flare,
    );
    final dot = Paint()..color = CrowdHopsColors.ink;
    for (final x in const [5.0, 22.0, 39.0]) {
      canvas.drawCircle(Offset(x, 19), 4.5, dot);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// The landing hero card's badge: a night disc with the pink radar arrow.
class _RadarBadgePainter extends CustomPainter {
  const _RadarBadgePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 52;
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(s);
    canvas.drawCircle(Offset.zero, 25, Paint()..color = CrowdHopsColors.night);
    canvas.rotate(0.6);
    final arrow = Path()
      ..moveTo(0, -16)
      ..lineTo(11, 12)
      ..lineTo(0, 6)
      ..lineTo(-11, 12)
      ..close();
    canvas.drawPath(arrow, Paint()..color = CrowdHopsColors.flare);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// The landing hero, simplified: a crowd seen from above and a signal hopping
/// from phone to phone, from Ana down to you.
class _CrowdPainter extends CustomPainter {
  final Animation<double> t;

  _CrowdPainter(this.t) : super(repaint: t);

  static const _skyTop = Color(0xFF55266F);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final rect = Offset.zero & size;

    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topRight,
          end: Alignment(-0.4, 1),
          colors: [_skyTop, CrowdHopsColors.ground],
        ).createShader(rect),
    );

    // A promenade path across the crowd.
    canvas.drawPath(
      Path()
        ..moveTo(-40, h * 0.62)
        ..quadraticBezierTo(w * 0.45, h * 0.30, w + 40, h * 0.44),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 64
        ..color = const Color(0xFF35205C),
    );

    // Crowd: deterministic so it doesn't jump between frames.
    final rnd = math.Random(5);
    const tones = [
      CrowdHopsColors.line,
      CrowdHopsColors.soft,
      Color(0xFF9B83D6),
      CrowdHopsColors.cream,
    ];
    final crowd = Paint();
    final shadow = Paint()..color = CrowdHopsColors.deep.withValues(alpha: 0.5);
    final count = (w * h / 1500).clamp(40, 260).round();
    for (var i = 0; i < count; i++) {
      final p = Offset(rnd.nextDouble() * w, rnd.nextDouble() * h);
      final r = 4.0 + rnd.nextDouble() * 2.5;
      canvas.drawCircle(p.translate(-2, 2.5), r, shadow);
      crowd.color = tones[rnd.nextInt(tones.length)].withValues(alpha: 0.85);
      canvas.drawCircle(p, r, crowd);
    }

    // The relay route: Ana (top right) to you (bottom left, above the card).
    // Pinned to the open band between the headline and the card (the hero
    // column puts 200 px of space there), not to the hero's full height.
    const y = 196.0;
    final route = [
      Offset(w * 0.84, y - 6),
      Offset(w * 0.66, y + 26),
      Offset(w * 0.50, y - 4),
      Offset(w * 0.34, y + 30),
      Offset(w * 0.17, y + 6),
    ];
    final sig = CrowdHopsColors.flare;

    final dash = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round
      ..color = sig.withValues(alpha: 0.85);
    for (var i = 1; i < route.length; i++) {
      _dashedCurve(canvas, route[i - 1], route[i], dash);
    }

    // Halos on the phones carrying the signal.
    final progress = t.value * (route.length - 1);
    final reached = progress.floor();
    for (var i = 0; i < route.length; i++) {
      final lit = i <= reached;
      canvas.drawCircle(
        route[i],
        17,
        Paint()
          ..color = lit
              ? sig.withValues(alpha: 0.34)
              : Colors.white.withValues(alpha: 0.14),
      );
      canvas.drawCircle(route[i], 6, Paint()..color = Colors.white);
    }

    // A ring pulsing out of the phone that just received the signal.
    final f = progress - reached;
    canvas.drawCircle(
      route[reached],
      12 + f * 26,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = sig.withValues(alpha: 1 - f),
    );

    // The packet in flight.
    if (reached < route.length - 1) {
      final a = route[reached], b = route[reached + 1];
      final c = _ctrl(a, b);
      final trail = Path();
      for (var k = 0; k <= 6; k++) {
        final q = _at(a, c, b, math.max(0, f - 0.4 + k / 6 * 0.4));
        k == 0 ? trail.moveTo(q.dx, q.dy) : trail.lineTo(q.dx, q.dy);
      }
      canvas.drawPath(
        trail,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 5
          ..color = sig,
      );
      canvas.drawCircle(_at(a, c, b, f), 6, Paint()..color = Colors.white);
    }

    _person(canvas, route.first, 'Ana', CrowdHopsColors.cream);
    _person(canvas, route.last, 'Tu', sig);
  }

  void _person(Canvas canvas, Offset p, String label, Color col) {
    canvas.drawCircle(
      p,
        21,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = CrowdHopsColors.flare,
    );
    canvas.drawCircle(p, 9, Paint()..color = col);

    final tp = TextPainter(
      text: TextSpan(
        text: label,
        style: const TextStyle(
          fontFamily: 'InterTight',
          fontWeight: FontWeight.w700,
          fontSize: 15,
          color: CrowdHopsColors.ink,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final tag = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: p.translate(0, -34),
        width: tp.width + 18,
        height: 24,
      ),
      const Radius.circular(12),
    );
    canvas.drawRRect(tag, Paint()..color = col);
    tp.paint(
      canvas,
      Offset(tag.center.dx - tp.width / 2, tag.center.dy - tp.height / 2),
    );
  }

  static Offset _ctrl(Offset a, Offset b) {
    final m = (a + b) / 2;
    final d = b - a;
    return m + Offset(d.dy, -d.dx) * 0.25;
  }

  static Offset _at(Offset a, Offset c, Offset b, double u) {
    final v = 1 - u;
    return a * (v * v) + c * (2 * v * u) + b * (u * u);
  }

  static void _dashedCurve(Canvas canvas, Offset a, Offset b, Paint paint) {
    final c = _ctrl(a, b);
    final path = Path()
      ..moveTo(a.dx, a.dy)
      ..quadraticBezierTo(c.dx, c.dy, b.dx, b.dy);
    for (final m in path.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 10) {
        canvas.drawPath(m.extractPath(d, math.min(d + 3, m.length)), paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _CrowdPainter old) => false;
}
