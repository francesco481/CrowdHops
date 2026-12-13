import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../theme/crowdhops_theme.dart';

bool _animationsDisabled(BuildContext context) =>
    MediaQuery.maybeOf(context)?.disableAnimations ?? false;

/// #1 — Interactive 3D perspective tilt on touch/drag without stealing taps.
class TouchTilt3D extends StatefulWidget {
  final Widget child;
  final double maxTiltDeg;
  final BorderRadius? glareRadius;

  const TouchTilt3D({
    super.key,
    required this.child,
    this.maxTiltDeg = 9.0,
    this.glareRadius,
  });

  @override
  State<TouchTilt3D> createState() => _TouchTilt3DState();
}

class _TouchTilt3DState extends State<TouchTilt3D> {
  Offset _norm = Offset.zero; // -1..1
  bool _active = false;

  void _updateFromLocal(Offset local, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final nx = ((local.dx / size.width) * 2 - 1).clamp(-1.0, 1.0);
    final ny = ((local.dy / size.height) * 2 - 1).clamp(-1.0, 1.0);
    setState(() {
      _active = true;
      _norm = Offset(nx, ny);
    });
  }

  void _reset() {
    if (!_active && _norm == Offset.zero) return;
    setState(() {
      _active = false;
      _norm = Offset.zero;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_animationsDisabled(context)) return widget.child;
    final maxRad = widget.maxTiltDeg * math.pi / 180.0;

    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (e) {
        final box = context.findRenderObject() as RenderBox?;
        if (box != null) _updateFromLocal(e.localPosition, box.size);
      },
      onPointerMove: (e) {
        final box = context.findRenderObject() as RenderBox?;
        if (box != null) _updateFromLocal(e.localPosition, box.size);
      },
      onPointerUp: (_) => _reset(),
      onPointerCancel: (_) => _reset(),
      child: TweenAnimationBuilder<Offset>(
        tween: Tween<Offset>(end: _norm),
        duration: Duration(milliseconds: _active ? 90 : 320),
        curve: _active ? Curves.easeOut : Curves.easeOutBack,
        builder: (context, val, child) {
          final rotX = -val.dy * maxRad;
          final rotY = val.dx * maxRad;
          final matrix = Matrix4.identity()
            ..setEntry(3, 2, 0.0016)
            ..rotateX(rotX)
            ..rotateY(rotY);
          return Transform(
            alignment: Alignment.center,
            transform: matrix,
            child: Stack(
              alignment: Alignment.center,
              children: [
                child!,
                if (val.distance > 0.02 && widget.glareRadius != null)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: ClipRRect(
                        borderRadius: widget.glareRadius!,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: RadialGradient(
                              center: Alignment(-val.dx * 0.8, -val.dy * 0.8),
                              radius: 1.1,
                              colors: [
                                Colors.white.withValues(
                                    alpha: (val.distance * 0.18).clamp(0.0, 0.2)),
                                Colors.transparent,
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
        child: widget.child,
      ),
    );
  }
}

/// #2 & #3 — Single-child elastic Number Pop-in / Text State Swap.
/// Keeps exactly ONE Text widget in the tree at all times (zero duplicate
/// finders in widget tests) and settles in 240ms.
class PopNumberText extends StatefulWidget {
  final String text;
  final TextStyle? style;
  final TextAlign? textAlign;
  final int? maxLines;
  final TextOverflow? overflow;

  const PopNumberText(
    this.text, {
    super.key,
    this.style,
    this.textAlign,
    this.maxLines,
    this.overflow,
  });

  @override
  State<PopNumberText> createState() => _PopNumberTextState();
}

class _PopNumberTextState extends State<PopNumberText>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
    value: 1.0,
  );

  @override
  void didUpdateWidget(covariant PopNumberText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.text != oldWidget.text && !_animationsDisabled(context)) {
      _ctrl.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, child) {
        final t = Curves.easeOutBack.transform(_ctrl.value.clamp(0.0, 1.0));
        final opacity = _ctrl.value.clamp(0.35, 1.0);
        final scale = 0.84 + 0.16 * t;
        final dy = (1.0 - t) * 5.0;
        return Opacity(
          opacity: opacity,
          child: Transform.translate(
            offset: Offset(0, dy),
            child: Transform.scale(
              scale: scale,
              child: child,
            ),
          ),
        );
      },
      child: Text(
        widget.text,
        style: widget.style,
        textAlign: widget.textAlign,
        maxLines: widget.maxLines,
        overflow: widget.overflow,
      ),
    );
  }
}

/// #6 — Single-child Icon Swap morph (pop + slight rotation on state change).
class SwapIcon extends StatefulWidget {
  final IconData icon;
  final double size;
  final Color? color;

  const SwapIcon({
    super.key,
    required this.icon,
    this.size = 18,
    this.color,
  });

  @override
  State<SwapIcon> createState() => _SwapIconState();
}

class _SwapIconState extends State<SwapIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
    value: 1.0,
  );

  @override
  void didUpdateWidget(covariant SwapIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((widget.icon != oldWidget.icon || widget.color != oldWidget.color) &&
        !_animationsDisabled(context)) {
      _ctrl.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, child) {
        final t = Curves.easeOutBack.transform(_ctrl.value.clamp(0.0, 1.0));
        final scale = 0.65 + 0.35 * t;
        final angle = (1.0 - t) * -0.35;
        return Transform.rotate(
          angle: angle,
          child: Transform.scale(scale: scale, child: child),
        );
      },
      child: Icon(widget.icon, size: widget.size, color: widget.color),
    );
  }
}

/// #4 + #7 — Confetti Burst + Animated Success Checkmark (finite 850ms).
class ConfettiSuccessCheck extends StatefulWidget {
  final double size;
  final Color color;

  const ConfettiSuccessCheck({
    super.key,
    this.size = 54,
    this.color = CrowdHopsColors.mint,
  });

  @override
  State<ConfettiSuccessCheck> createState() => _ConfettiSuccessCheckState();
}

class _ConfettiSuccessCheckState extends State<ConfettiSuccessCheck>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 850),
  );

  @override
  void initState() {
    super.initState();
    HapticFeedback.lightImpact();
    _ctrl.forward();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_animationsDisabled(context)) {
      _ctrl.value = 1.0;
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.size * 2.5,
      height: widget.size * 1.6,
      child: AnimatedBuilder(
        animation: _ctrl,
        builder: (context, _) {
          return CustomPaint(
            painter: _ConfettiCheckPainter(
              progress: _ctrl.value,
              checkRadius: widget.size * 0.46,
              color: widget.color,
            ),
          );
        },
      ),
    );
  }
}

class _ConfettiCheckPainter extends CustomPainter {
  final double progress;
  final double checkRadius;
  final Color color;

  static const _palette = [
    CrowdHopsColors.flare,
    CrowdHopsColors.sky,
    CrowdHopsColors.mint,
    CrowdHopsColors.gold,
    CrowdHopsColors.flareHot,
  ];

  const _ConfettiCheckPainter({
    required this.progress,
    required this.checkRadius,
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);

    // 1. Confetti burst particles (0.05 .. 1.0, fading cleanly by 1.0)
    if (progress > 0.04 && progress < 1.0) {
      final pt = ((progress - 0.04) / 0.96).clamp(0.0, 1.0);
      final fade = (1.0 - Curves.easeIn.transform(pt)).clamp(0.0, 1.0);
      const count = 22;
      for (var i = 0; i < count; i++) {
        final angle = (i / count) * math.pi * 2 + (i.isEven ? 0.13 : -0.09);
        final speed = checkRadius * (1.25 + (i % 4) * 0.36);
        final dist = speed * Curves.easeOutCubic.transform(pt);
        final gravity = 18.0 * pt * pt;
        final pos = Offset(
          center.dx + math.cos(angle) * dist,
          center.dy + math.sin(angle) * dist * 0.78 + gravity,
        );
        final paint = Paint()
          ..color = _palette[i % _palette.length].withValues(alpha: fade);
        canvas.save();
        canvas.translate(pos.dx, pos.dy);
        canvas.rotate(angle + pt * 4.0 * (i.isEven ? 1 : -1));
        if (i % 3 == 0) {
          canvas.drawCircle(Offset.zero, 2.7, paint);
        } else {
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              const Rect.fromLTWH(-3.2, -1.6, 6.4, 3.2),
              const Radius.circular(1.2),
            ),
            paint,
          );
        }
        canvas.restore();
      }
    }

    // 2. Elastic circle badge + animated stroke checkmark
    final badgeT =
        Curves.easeOutBack.transform((progress / 0.48).clamp(0.0, 1.0));
    final r = checkRadius * badgeT;
    if (r <= 0.5) return;

    final fillPaint = Paint()..color = color.withValues(alpha: 0.18);
    final ringPaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.6;
    canvas.drawCircle(center, r, fillPaint);
    canvas.drawCircle(center, r, ringPaint);

    final checkT =
        Curves.easeOutCubic.transform(((progress - 0.22) / 0.42).clamp(0.0, 1.0));
    if (checkT <= 0) return;

    final p1 = Offset(center.dx - r * 0.40, center.dy + r * 0.02);
    final p2 = Offset(center.dx - r * 0.10, center.dy + r * 0.32);
    final p3 = Offset(center.dx + r * 0.44, center.dy - r * 0.28);

    final path = Path()..moveTo(p1.dx, p1.dy);
    if (checkT < 0.42) {
      final seg = checkT / 0.42;
      path.lineTo(
        p1.dx + (p2.dx - p1.dx) * seg,
        p1.dy + (p2.dy - p1.dy) * seg,
      );
    } else {
      path.lineTo(p2.dx, p2.dy);
      final seg = (checkT - 0.42) / 0.58;
      path.lineTo(
        p2.dx + (p3.dx - p2.dx) * seg,
        p2.dy + (p3.dy - p2.dy) * seg,
      );
    }

    final checkPaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(path, checkPaint);
  }

  @override
  bool shouldRepaint(covariant _ConfettiCheckPainter oldDelegate) =>
      oldDelegate.progress != progress;
}

/// #10 — Horizontal damped Error State Shake triggered whenever [errorText]
/// transitions to a non-empty error or [shakeCount] increments.
class ErrorShake extends StatefulWidget {
  final Widget child;
  final String? errorText;
  final int shakeTrigger;

  const ErrorShake({
    super.key,
    required this.child,
    this.errorText,
    this.shakeTrigger = 0,
  });

  @override
  State<ErrorShake> createState() => _ErrorShakeState();
}

class _ErrorShakeState extends State<ErrorShake>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 380),
  );

  @override
  void didUpdateWidget(covariant ErrorShake oldWidget) {
    super.didUpdateWidget(oldWidget);
    final newErr = widget.errorText != null &&
        widget.errorText!.isNotEmpty &&
        widget.errorText != oldWidget.errorText;
    final triggered = widget.shakeTrigger != oldWidget.shakeTrigger;
    if ((newErr || triggered) && !_animationsDisabled(context)) {
      HapticFeedback.mediumImpact();
      _ctrl.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, child) {
        final t = _ctrl.value;
        final dx = t <= 0 || t >= 1
            ? 0.0
            : math.sin(t * math.pi * 5.0) * (1.0 - t) * 11.0;
        return Transform.translate(offset: Offset(dx, 0), child: child);
      },
      child: widget.child,
    );
  }
}

/// #11 — Input clear button that dissolves in/out smoothly as text appears.
class DissolveClearButton extends StatelessWidget {
  final bool visible;
  final VoidCallback onClear;

  const DissolveClearButton({
    super.key,
    required this.visible,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedOpacity(
      opacity: visible ? 1.0 : 0.0,
      duration: const Duration(milliseconds: 180),
      child: AnimatedScale(
        scale: visible ? 1.0 : 0.55,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutBack,
        child: IgnorePointer(
          ignoring: !visible,
          child: IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: () {
              HapticFeedback.selectionClick();
              onClear();
            },
            icon: const Icon(
              Icons.cancel_rounded,
              size: 18,
              color: CrowdHopsColors.muted,
            ),
          ),
        ),
      ),
    );
  }
}

/// #17 — Dynamic-Island style elastic Toast Open entrance.
class SpringToastEntrance extends StatefulWidget {
  final String toastKey;
  final Widget child;

  const SpringToastEntrance({
    super.key,
    required this.toastKey,
    required this.child,
  });

  @override
  State<SpringToastEntrance> createState() => _SpringToastEntranceState();
}

class _SpringToastEntranceState extends State<SpringToastEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 360),
  )..forward();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_animationsDisabled(context)) {
      _ctrl.value = 1.0;
    }
  }

  @override
  void didUpdateWidget(covariant SpringToastEntrance oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.toastKey != oldWidget.toastKey &&
        !_animationsDisabled(context)) {
      _ctrl.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, child) {
        final t = Curves.easeOutBack.transform(_ctrl.value.clamp(0.0, 1.0));
        final opacity = (_ctrl.value * 1.8).clamp(0.0, 1.0);
        final dy = (1.0 - t) * -28.0;
        final scale = 0.90 + 0.10 * t;
        return Opacity(
          opacity: opacity,
          child: Transform.translate(
            offset: Offset(0, dy),
            child: Transform.scale(scale: scale, child: child),
          ),
        );
      },
      child: widget.child,
    );
  }
}
