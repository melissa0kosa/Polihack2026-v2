import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// A thin ornament for the edge of a card: a star in the middle and a swirl
/// with dots on each side. Decorative only (not read by screen readers).
class Flourish extends StatelessWidget {
  const Flourish({
    super.key,
    required this.color,
    this.width = 240,
    this.upsideDown = false,
  });

  final Color color;
  final double width;

  /// For the bottom edge: the swirls curl up instead of down.
  final bool upsideDown;

  /// Height per unit of width.
  static const aspect = _Ornament.height / _Ornament.width;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      // Shrinks to fit a narrow card.
      final w = math.min(width, constraints.maxWidth);
      Widget art = CustomPaint(
        size: Size(w, w * aspect),
        painter: _FlourishPainter(color),
      );
      if (upsideDown) {
        art = Transform.flip(flipY: true, child: art);
      }
      return IgnorePointer(child: ExcludeSemantics(child: art));
    },
  );
}

/// The drawing, in a [width] x [height] box; the right half is drawn and
/// mirrored for the left.
abstract final class _Ornament {
  static const width = 300.0;
  static const height = 40.0;
  static const centre = Offset(width / 2, 20);

  /// From the star out to the curl at the end.
  static Path swirl() => Path()
    ..moveTo(163, 25)
    ..cubicTo(178, 22, 192, 12, 206, 12)
    ..cubicTo(221, 12, 231, 21, 236, 27)
    // Small loop.
    ..cubicTo(240, 33, 230, 36, 227, 30)
    ..cubicTo(224, 24, 233, 20, 240, 23)
    // Up into the curl at the end, spiralling in.
    ..cubicTo(248, 26, 252, 10, 263, 7)
    ..cubicTo(275, 4, 289, 10, 287, 20)
    ..cubicTo(285, 29, 273, 32, 268, 26)
    ..cubicTo(264, 21, 269, 15, 275, 17)
    ..cubicTo(279, 19, 278, 24, 274, 24);

  static const dots = [Offset(250, 30), Offset(257, 34), Offset(262, 28)];
  static const dotRadius = 2.0;

  static Path star() {
    final path = Path();
    for (var i = 0; i < 10; i++) {
      final r = i.isEven ? 10.5 : 4.4;
      final a = -math.pi / 2 + i * math.pi / 5;
      final p = centre + Offset(math.cos(a) * r, math.sin(a) * r);
      i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
    }
    return path..close();
  }
}

class _FlourishPainter extends CustomPainter {
  const _FlourishPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / _Ornament.width;
    canvas.save();
    canvas.scale(scale);

    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final fill = Paint()..color = color;

    final swirl = _Ornament.swirl();
    // Mirror around the centre line for the left half.
    final mirror = Matrix4.identity()
      ..translateByDouble(_Ornament.width, 0, 0, 1)
      ..scaleByDouble(-1, 1, 1, 1);
    for (final half in [swirl, swirl.transform(mirror.storage)]) {
      canvas.drawPath(half, stroke);
    }
    for (final d in _Ornament.dots) {
      canvas.drawCircle(d, _Ornament.dotRadius, fill);
      canvas.drawCircle(
        Offset(_Ornament.width - d.dx, d.dy),
        _Ornament.dotRadius,
        fill,
      );
    }
    canvas.drawPath(_Ornament.star(), fill);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_FlourishPainter old) => old.color != color;
}
