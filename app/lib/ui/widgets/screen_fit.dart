import 'package:flutter/widgets.dart';

/// Makes the whole interface follow the width of the phone it runs on.
///
/// The screens are drawn for a phone 390 points wide. On a narrower or wider
/// phone everything below this widget (text, icons, paddings, sheets) is laid
/// out at that width and scaled to the real one, so nothing is cut off on a
/// small phone and nothing looks lost on a large one. Tablets, desktop and the
/// web (600 points and wider) are left as they are.
class ScreenFit extends StatelessWidget {
  const ScreenFit({super.key, required this.child});

  final Widget child;

  /// The width the screens are designed for.
  static const double designWidth = 390;

  /// From this width up the interface is not scaled.
  static const double phoneMaxWidth = 600;
  static const double _minScale = 0.75;
  static const double _maxScale = 1.3;

  /// How much the interface is scaled on a screen [width] points wide.
  static double scaleFor(double width) {
    if (width <= 0 || width >= phoneMaxWidth) return 1;
    return (width / designWidth).clamp(_minScale, _maxScale);
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final scale = scaleFor(media.size.width);
    if ((scale - 1).abs() < 0.01) return child;
    final logical = media.size / scale;
    return MediaQuery(
      // Everything inside measures a screen of the design width; insets
      // (notch, keyboard) are converted to the same units.
      data: media.copyWith(
        size: logical,
        devicePixelRatio: media.devicePixelRatio * scale,
        padding: media.padding / scale,
        viewPadding: media.viewPadding / scale,
        viewInsets: media.viewInsets / scale,
        systemGestureInsets: media.systemGestureInsets / scale,
      ),
      child: FittedBox(
        fit: BoxFit.fill,
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: logical.width,
          height: logical.height,
          child: child,
        ),
      ),
    );
  }
}
