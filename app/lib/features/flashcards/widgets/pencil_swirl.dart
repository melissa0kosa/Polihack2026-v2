import 'package:material_ui/material_ui.dart';

import '../../../app/theme.dart';

/// A loose pencil swirl with two sparkles, drawn beside the cards. [mirrored]
/// flips it for the left side.
class PencilSwirl extends StatelessWidget {
  const PencilSwirl({super.key, this.mirrored = false, this.width = 72});

  final bool mirrored;
  final double width;

  @override
  Widget build(BuildContext context) {
    final color = AppPalette.of(context).muted;
    return ExcludeSemantics(
      child: Transform.flip(
        flipX: mirrored,
        child: CustomPaint(
          size: Size(width, width * 2.5),
          painter: _SwirlPainter(color),
        ),
      ),
    );
  }
}

class _SwirlPainter extends CustomPainter {
  _SwirlPainter(this.color);

  final Color color;

  /// The drawing, in a 100 × 250 box.
  static final Path _line = Path()
    // Arc over the top, ending in a small curl.
    ..moveTo(30, 62)
    ..cubicTo(22, 18, 70, 2, 84, 30)
    ..cubicTo(92, 48, 72, 58, 66, 48)
    ..cubicTo(62, 40, 74, 38, 74, 46)
    // The long S down the middle, with a loop.
    ..moveTo(80, 40)
    ..cubicTo(100, 62, 82, 86, 58, 100)
    ..cubicTo(38, 112, 44, 130, 62, 122)
    ..cubicTo(80, 114, 80, 98, 70, 102)
    ..cubicTo(58, 106, 84, 130, 74, 150)
    ..cubicTo(66, 172, 40, 166, 36, 180)
    ..cubicTo(30, 194, 48, 198, 50, 188)
    ..cubicTo(54, 176, 30, 176, 24, 196)
    ..cubicTo(16, 224, 34, 240, 54, 246)
    // A small spiral beside the top sparkle.
    ..moveTo(42, 80)
    ..cubicTo(32, 84, 28, 70, 37, 68)
    ..cubicTo(44, 67, 46, 75, 41, 76);

  static Path _sparkle(Offset c, double h, double w) {
    final k = h * 0.12;
    return Path()
      ..moveTo(c.dx, c.dy - h)
      ..quadraticBezierTo(c.dx + 1, c.dy - k, c.dx + w, c.dy)
      ..quadraticBezierTo(c.dx + 1, c.dy + k, c.dx, c.dy + h)
      ..quadraticBezierTo(c.dx - 1, c.dy + k, c.dx - w, c.dy)
      ..quadraticBezierTo(c.dx - 1, c.dy - k, c.dx, c.dy - h);
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 100, size.height / 250);
    final pencil = Paint()
      ..color = color.withValues(alpha: 0.75)
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.3;
    canvas.drawPath(_line, pencil);
    // A second, fainter pass, as a pencil line goes over itself.
    canvas.drawPath(
      _line.shift(const Offset(0.9, 0.6)),
      pencil
        ..color = color.withValues(alpha: 0.3)
        ..strokeWidth = 0.9,
    );
    final star = Paint()
      ..color = color.withValues(alpha: 0.8)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    canvas.drawPath(_sparkle(const Offset(30, 56), 24, 16), star);
    canvas.drawPath(_sparkle(const Offset(72, 168), 18, 13), star);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SwirlPainter old) => old.color != color;
}
