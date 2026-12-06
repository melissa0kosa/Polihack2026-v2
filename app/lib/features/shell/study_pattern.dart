import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../app/theme_soft.dart';

/// Quiet geometric backgrounds for large empty surfaces: card backgrounds,
/// empty states, the welcome screen. Never behind body text or small text,
/// and at most one per screen.
///
/// Thin 1 px strokes, wide spacing (28-32 px), no filled shapes and no
/// animation, in a few percent of the ink, never the accent. Each pattern
/// fades out from one corner ([PatternLayer.from]) so text sits on a plain
/// area. Off when [AppPalette.patterns] is false: the Background patterns
/// setting, the largest text size or OpenDyslexic.
enum StudyPattern {
  dots,
  grid,
  arcs,
  plus;

  /// A stable pattern per card, so the same card always looks the same.
  static StudyPattern forId(String id) =>
      values[id.codeUnits.fold(0, (a, b) => a + b) % values.length];
}

/// The pattern colour: ink at 5% (light) or 7% (dark).
Color patternColor(BuildContext context) {
  final p = AppPalette.of(context);
  final dark = Theme.of(context).brightness == Brightness.dark;
  return p.ink.withValues(alpha: dark ? 0.07 : 0.05);
}

/// [pattern] painted over its whole area, fading out from [from]. Draws
/// nothing when patterns are off.
class PatternLayer extends StatelessWidget {
  const PatternLayer({
    super.key,
    required this.pattern,
    this.from = Alignment.topRight,
  });

  final StudyPattern pattern;

  /// The corner where the pattern is strongest.
  final Alignment from;

  @override
  Widget build(BuildContext context) {
    if (!AppPalette.of(context).patterns) return const SizedBox.expand();
    return IgnorePointer(
      child: CustomPaint(
        size: Size.infinite,
        painter: PatternPainter(pattern, patternColor(context), from),
      ),
    );
  }
}

/// A raised card with [pattern] behind its [child].
class PatternedSurface extends StatelessWidget {
  const PatternedSurface({
    super.key,
    required this.pattern,
    required this.child,
    this.from = Alignment.topRight,
    this.color,
  });

  /// The same card, with no pattern: for flashcards, where it distracted.
  const PatternedSurface.plain({super.key, required this.child, this.color})
    : pattern = null,
      from = Alignment.topRight;

  final StudyPattern? pattern;
  final Widget child;
  final Alignment from;

  /// Card fill; defaults to the palette's raised surface.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color ?? p.raised,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Soft.hairline(p.border)),
        boxShadow: Soft.shadows(context),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: pattern == null
            ? child
            : Stack(
                children: [
                  Positioned.fill(
                    child: PatternLayer(pattern: pattern!, from: from),
                  ),
                  child,
                ],
              ),
      ),
    );
  }
}

/// A very soft radial glow of the bulb's amber (4%), the one decorative
/// use of colour. Nothing when patterns are off.
class SparkGlow extends StatelessWidget {
  const SparkGlow({super.key, this.center = Alignment.topRight});

  final Alignment center;

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    if (!p.patterns) return const SizedBox.expand();
    return IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: center,
            radius: 1.1,
            colors: [
              p.spark.withValues(alpha: 0.04),
              p.spark.withValues(alpha: 0),
            ],
          ),
        ),
        child: const SizedBox.expand(),
      ),
    );
  }
}

@visibleForTesting
class PatternPainter extends CustomPainter {
  PatternPainter(this.pattern, this.color, this.from);

  final StudyPattern pattern;
  final Color color;
  final Alignment from;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    // Paint, then fade with a radial mask so the far side stays plain.
    canvas.saveLayer(rect, Paint());
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke;
    switch (pattern) {
      case StudyPattern.dots:
        paint.style = PaintingStyle.fill;
        const step = 28.0;
        for (var y = step / 2; y < size.height; y += step) {
          for (var x = step / 2; x < size.width; x += step) {
            canvas.drawCircle(Offset(x, y), 1.2, paint);
          }
        }
      case StudyPattern.grid:
        const step = 32.0;
        for (var x = step; x < size.width; x += step) {
          canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
        }
        for (var y = step; y < size.height; y += step) {
          canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
        }
      case StudyPattern.arcs:
        final corner = from.withinRect(rect);
        final maxR = math.sqrt(
          size.width * size.width + size.height * size.height,
        );
        for (var r = 32.0; r < maxR; r += 32) {
          canvas.drawCircle(corner, r, paint);
        }
      case StudyPattern.plus:
        const step = 32.0, arm = 3.0;
        for (var y = step / 2; y < size.height; y += step) {
          for (var x = step / 2; x < size.width; x += step) {
            canvas
              ..drawLine(Offset(x - arm, y), Offset(x + arm, y), paint)
              ..drawLine(Offset(x, y - arm), Offset(x, y + arm), paint);
          }
        }
    }
    canvas.drawRect(
      rect,
      Paint()
        ..blendMode = BlendMode.dstIn
        ..shader = RadialGradient(
          center: from,
          radius: 1.2,
          colors: const [Color(0xFFFFFFFF), Color(0x00FFFFFF)],
        ).createShader(rect),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(PatternPainter old) =>
      old.pattern != pattern || old.color != color || old.from != from;
}
