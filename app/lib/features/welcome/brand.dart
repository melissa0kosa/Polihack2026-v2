import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';

/// The app's name, slogan and logo: change them here and every screen
/// follows.
abstract final class Brand {
  static const name = 'Sparq';
  static const slogan = 'Your lectures, turned into a plan.';

  /// The wordmark's font (#219: Fredoka, weight 500).
  static const font = 'Fredoka';
}

/// The Sparq mark (#219, option C "fine line with a soft glow"): a bulb with
/// a spark, in the palette's `ink`, rays in `muted` and a soft halo behind
/// the spark. [size] is the width; the mark is 120 × 108, so the height is
/// `size * 0.9`.
class BrandLogo extends StatelessWidget {
  const BrandLogo({super.key, this.size = 64});

  final double size;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Semantics(
      label: '${Brand.name} logo',
      image: true,
      child: CustomPaint(
        size: Size(size, size * BrandMarkPainter.aspect),
        painter: BrandMarkPainter(
          ink: palette.ink,
          rays: palette.muted,
          haloOpacity: dark ? 0.45 : 0.22,
        ),
      ),
    );
  }
}

/// Paints the mark from its 120 × 108 SVG (see #219), scaled to the canvas
/// width.
class BrandMarkPainter extends CustomPainter {
  const BrandMarkPainter({
    required this.ink,
    required this.rays,
    required this.haloOpacity,
  });

  /// Height / width of the mark.
  static const aspect = 108 / 120;

  final Color ink;
  final Color rays;

  /// Halo opacity at the centre: 0.22 on light themes, 0.45 on dark.
  final double haloOpacity;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 120);

    const glowCentre = Offset(60, 47);
    canvas.drawCircle(
      glowCentre,
      28,
      Paint()
        ..shader = RadialGradient(
          colors: [
            ink.withValues(alpha: haloOpacity),
            ink.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromCircle(center: glowCentre, radius: 28)),
    );

    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = ink;

    // M47 82 C47 72 30 66 30 47 A30 30 0 1 1 90 47 C90 66 73 72 73 82 Z
    final bulb = Path()
      ..moveTo(47, 82)
      ..cubicTo(47, 72, 30, 66, 30, 47)
      ..arcToPoint(
        const Offset(90, 47),
        radius: const Radius.circular(30),
        largeArc: true,
      )
      ..cubicTo(90, 66, 73, 72, 73, 82)
      ..close();
    canvas.drawPath(bulb, line);

    final rayPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round
      ..color = rays;
    for (final (from, to) in const [
      (Offset(60, 3), Offset(60, 9)),
      (Offset(28.9, 15.9), Offset(33.1, 20.1)),
      (Offset(91.1, 15.9), Offset(86.9, 20.1)),
      (Offset(16, 47), Offset(22, 47)),
      (Offset(98, 47), Offset(104, 47)),
    ]) {
      canvas.drawLine(from, to, rayPaint);
    }

    canvas
      ..drawLine(const Offset(48, 92), const Offset(72, 92), line)
      ..drawLine(const Offset(52, 101), const Offset(68, 101), line);

    // M60 30 Q62 45 75 47 Q62 49 60 64 Q58 49 45 47 Q58 45 60 30 Z
    final spark = Path()
      ..moveTo(60, 30)
      ..quadraticBezierTo(62, 45, 75, 47)
      ..quadraticBezierTo(62, 49, 60, 64)
      ..quadraticBezierTo(58, 49, 45, 47)
      ..quadraticBezierTo(58, 45, 60, 30)
      ..close();
    canvas.drawPath(spark, Paint()..color = ink);

    canvas.restore();
  }

  @override
  bool shouldRepaint(BrandMarkPainter old) =>
      old.ink != ink || old.rays != rays || old.haloOpacity != haloOpacity;
}

/// Logo, name and slogan, stacked and centred. The name is the Fredoka
/// wordmark, sized so the mark is about 3.3 × its capital height (#219).
class BrandBlock extends StatelessWidget {
  const BrandBlock({super.key, this.logoSize = 72});

  final double logoSize;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = AppPalette.of(context);
    // Fredoka's capitals are about 0.7 of the font size.
    final nameSize = logoSize * BrandMarkPainter.aspect / 3.3 / 0.7;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        BrandLogo(size: logoSize),
        const SizedBox(height: 16),
        Text(
          Brand.name,
          style: TextStyle(
            fontFamily: Brand.font,
            fontSize: nameSize,
            fontWeight: FontWeight.w500,
            fontVariations: const [FontVariation.weight(500)],
            height: 1.1,
            color: palette.ink,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        Text(
          Brand.slogan,
          style: theme.textTheme.titleMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
          textAlign: TextAlign.center,
        ),
      ],
    );
  }
}
