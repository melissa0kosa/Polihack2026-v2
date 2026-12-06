import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../app/theme_soft.dart';

/// Subtle geometric backgrounds for flashcards and quiz cards.
enum StudyPattern {
  dots,
  grid,
  arcs;

  /// A stable pattern per card, so the same card always looks the same.
  static StudyPattern forId(String id) =>
      values[id.codeUnits.fold(0, (a, b) => a + b) % values.length];
}

/// A raised card filled with [pattern] in blue-tinted gray at low opacity.
class PatternedSurface extends StatelessWidget {
  const PatternedSurface({
    super.key,
    required this.pattern,
    required this.child,
    this.opacity = 0.45,
    this.color,
  });

  /// The same card, with no pattern: for flashcards, where it distracted.
  const PatternedSurface.plain({super.key, required this.child, this.color})
    : pattern = null,
      opacity = 0;

  final StudyPattern? pattern;
  final Widget child;
  final double opacity;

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
            : CustomPaint(
                painter: _PatternPainter(
                  pattern!,
                  // Pattern lines lean towards the accent for a hint of colour.
                  Color.lerp(
                    p.border,
                    p.accent,
                    0.35,
                  )!.withValues(alpha: opacity),
                ),
                child: child,
              ),
      ),
    );
  }
}

class _PatternPainter extends CustomPainter {
  _PatternPainter(this.pattern, this.color);

  final StudyPattern pattern;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke;
    switch (pattern) {
      case StudyPattern.dots:
        paint.style = PaintingStyle.fill;
        const step = 18.0;
        for (var y = step / 2; y < size.height; y += step) {
          for (var x = step / 2; x < size.width; x += step) {
            canvas.drawCircle(Offset(x, y), 1.4, paint);
          }
        }
      case StudyPattern.grid:
        const step = 24.0;
        for (var x = 0.0; x < size.width; x += step) {
          canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
        }
        for (var y = 0.0; y < size.height; y += step) {
          canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
        }
      case StudyPattern.arcs:
        // Concentric quarter circles from the bottom-right corner.
        final corner = Offset(size.width, size.height);
        final maxR = math.sqrt(
          size.width * size.width + size.height * size.height,
        );
        for (var r = 28.0; r < maxR; r += 28) {
          canvas.drawArc(
            Rect.fromCircle(center: corner, radius: r),
            math.pi,
            math.pi / 2,
            false,
            paint,
          );
        }
    }
  }

  @override
  bool shouldRepaint(_PatternPainter old) =>
      old.pattern != pattern || old.color != color;
}
