import 'package:material_ui/material_ui.dart';

/// Soft (neumorphic) depth, kept gentle: a raised surface gets a light
/// highlight up-left and a soft shade down-right, so it looks pressed out
/// of the page rather than outlined. A faint hairline stays for contrast.
abstract final class Soft {
  /// The highlight and the shade for [brightness].
  static ({Color highlight, Color shade}) colors(Brightness brightness) =>
      brightness == Brightness.dark
      ? (highlight: const Color(0x0FFFFFFF), shade: const Color(0x8C05070A))
      : (highlight: const Color(0xE6FFFFFF), shade: const Color(0x66B3A58C));

  /// Shadows for a raised [BoxDecoration].
  static List<BoxShadow> shadows(BuildContext context, {double depth = 4}) {
    final c = colors(Theme.of(context).brightness);
    return [
      BoxShadow(
        color: c.shade,
        offset: Offset(depth, depth),
        blurRadius: depth * 3,
      ),
      BoxShadow(
        color: c.highlight,
        offset: Offset(-depth, -depth),
        blurRadius: depth * 3,
      ),
    ];
  }

  /// A hairline that only just separates a surface from the page.
  static Color hairline(Color border) => border.withValues(alpha: 0.45);
}

/// A rounded rectangle that paints [Soft] shadows around itself, for
/// [Material] shapes (cards, tiles) that can't take a [BoxDecoration].
class SoftBorder extends RoundedRectangleBorder {
  const SoftBorder({
    super.borderRadius,
    super.side,
    required this.highlight,
    required this.shade,
    this.depth = 4,
  });

  final Color highlight;
  final Color shade;
  final double depth;

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    final shape = getOuterPath(rect, textDirection: textDirection);
    // Only outside the shape: the border paints over the surface's content.
    canvas.save();
    canvas.clipPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(rect.inflate(depth * 8))
        ..addPath(shape, Offset.zero),
    );
    for (final (color, offset) in [
      (shade, Offset(depth, depth)),
      (highlight, Offset(-depth, -depth)),
    ]) {
      canvas.drawPath(
        shape.shift(offset),
        Paint()
          ..color = color
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, depth * 1.5),
      );
    }
    canvas.restore();
    super.paint(canvas, rect, textDirection: textDirection);
  }

  @override
  SoftBorder copyWith({BorderSide? side, BorderRadiusGeometry? borderRadius}) =>
      SoftBorder(
        side: side ?? this.side,
        borderRadius: borderRadius ?? this.borderRadius,
        highlight: highlight,
        shade: shade,
        depth: depth,
      );

  @override
  SoftBorder scale(double t) => SoftBorder(
    side: side.scale(t),
    borderRadius: borderRadius * t,
    highlight: highlight,
    shade: shade,
    depth: depth * t,
  );

  @override
  bool operator ==(Object other) =>
      other is SoftBorder &&
      other.side == side &&
      other.borderRadius == borderRadius &&
      other.highlight == highlight &&
      other.shade == shade &&
      other.depth == depth;

  @override
  int get hashCode => Object.hash(side, borderRadius, highlight, shade, depth);
}
