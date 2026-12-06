import 'dart:math';
import 'dart:ui' show PathMetric;

import 'package:material_ui/material_ui.dart';

import '../../../app/theme.dart';

/// A filament light bulb that reacts to an answer: right, it flickers and
/// then glows; wrong, it flickers, cracks and sheds glass. Decorative: the
/// feedback text next to it says the same in words.
///
/// Give it a new key per question, so it plays again.
class AnswerBulb extends StatefulWidget {
  const AnswerBulb({super.key, required this.lit, this.height = 110});

  /// True: the answer was right.
  final bool lit;
  final double height;

  static const duration = Duration(milliseconds: 1600);

  @override
  State<AnswerBulb> createState() => _AnswerBulbState();
}

class _AnswerBulbState extends State<AnswerBulb>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: AnswerBulb.duration,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Reduced motion: show the end state straight away.
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1;
    } else if (!_controller.isAnimating && _controller.value == 0) {
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return ExcludeSemantics(
      child: SizedBox(
        width: widget.height * 0.72,
        height: widget.height,
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) => CustomPaint(
            painter: BulbPainter(
              t: _controller.value,
              lit: widget.lit,
              ink: palette.ink,
              dark: dark,
            ),
          ),
        ),
      ),
    );
  }
}

/// Linear steps between (time, value) keyframes.
double _keyframes(double t, List<(double, double)> frames) {
  if (t <= frames.first.$1) return frames.first.$2;
  for (var i = 1; i < frames.length; i++) {
    final (t1, v1) = frames[i];
    if (t <= t1) {
      final (t0, v0) = frames[i - 1];
      return v0 + (v1 - v0) * ((t - t0) / (t1 - t0));
    }
  }
  return frames.last.$2;
}

@visibleForTesting
class BulbPainter extends CustomPainter {
  BulbPainter({
    required this.t,
    required this.lit,
    required this.ink,
    required this.dark,
  });

  /// Animation progress, 0 to 1.
  final double t;
  final bool lit;
  final Color ink;
  final bool dark;

  static const _warm = Color(0xFFFFC94D);
  static const _hot = Color(0xFFFFA51F);

  /// How bright the filament is now, 0 to 1.
  double get glow => lit
      ? _keyframes(t, const [
          (0, 0),
          (0.08, 0.7),
          (0.12, 0.05),
          (0.2, 0.9),
          (0.24, 0.2),
          (0.3, 0.5),
          (0.33, 0.1),
          (0.45, 1),
          (1, 1),
        ])
      : _keyframes(t, const [
          (0, 0),
          (0.06, 0.6),
          (0.1, 0),
          (0.16, 0.8),
          (0.22, 0),
        ]);

  /// How far the cracks have spread, 0 to 1 (wrong answers only).
  double get crack => lit ? 0 : ((t - 0.22) / 0.25).clamp(0.0, 1.0);

  /// The glass, in a 100 × 150 box.
  static final Path _glass = Path()
    ..moveTo(35, 106)
    ..cubicTo(34, 88, 10, 80, 10, 52)
    ..cubicTo(10, 26, 28, 10, 50, 10)
    ..cubicTo(72, 10, 90, 26, 90, 52)
    ..cubicTo(90, 80, 66, 88, 65, 106)
    ..close();

  static Path _filament({required bool broken}) {
    final p = Path()
      // Support wires.
      ..moveTo(44, 106)
      ..lineTo(42, 58)
      ..moveTo(56, 106)
      ..lineTo(58, 58);
    // The coil between them.
    const from = 42.0, to = 58.0;
    const steps = 24;
    var started = false;
    for (var i = 0; i <= steps; i++) {
      final x = from + (to - from) * i / steps;
      if (broken && i > 10 && i < 14) {
        started = false;
        continue;
      }
      final y = 58 - 6 * sin(i / steps * pi) + 2.2 * sin(i * pi / 2);
      if (!started) {
        p.moveTo(x, y);
        started = true;
      } else {
        p.lineTo(x, y);
      }
    }
    return p;
  }

  /// Jagged cracks spreading from the impact point.
  static final List<Path> _cracks = [
    Path()
      ..moveTo(66, 30)
      ..lineTo(58, 36)
      ..lineTo(50, 34)
      ..lineTo(40, 42)
      ..lineTo(30, 40)
      ..lineTo(18, 50),
    Path()
      ..moveTo(66, 30)
      ..lineTo(72, 42)
      ..lineTo(70, 54)
      ..lineTo(78, 64)
      ..lineTo(74, 78),
    Path()
      ..moveTo(66, 30)
      ..lineTo(62, 20)
      ..lineTo(54, 14),
    Path()
      ..moveTo(66, 30)
      ..lineTo(78, 26)
      ..lineTo(86, 36),
    Path()
      ..moveTo(50, 34)
      ..lineTo(48, 46)
      ..lineTo(36, 60)
      ..lineTo(32, 76),
  ];

  /// Glass shards: start, sideways speed, spin.
  static const _shards = [
    (Offset(68, 28), -14.0, 2.0),
    (Offset(72, 34), 18.0, -3.0),
    (Offset(62, 24), -6.0, 4.0),
    (Offset(76, 30), 24.0, 1.5),
    (Offset(66, 38), 4.0, -2.0),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    final scale = min(size.width / 100, size.height / 150);
    canvas.translate(
      (size.width - 100 * scale) / 2,
      (size.height - 150 * scale) / 2,
    );
    canvas.scale(scale);

    final g = glow;
    final c = crack;
    final outline = ink.withValues(alpha: 0.6);

    // Halo behind the glass.
    if (g > 0) {
      canvas.drawCircle(
        const Offset(50, 52),
        72,
        Paint()
          ..shader =
              RadialGradient(
                colors: [
                  _warm.withValues(alpha: 0.6 * g),
                  _warm.withValues(alpha: 0),
                ],
              ).createShader(
                Rect.fromCircle(center: const Offset(50, 52), radius: 72),
              ),
      );
    }

    // Glass.
    final clear = dark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.white.withValues(alpha: 0.55);
    canvas.drawPath(
      _glass,
      Paint()..color = Color.lerp(clear, _warm.withValues(alpha: 0.85), g)!,
    );
    // Soot where a broken filament burned.
    if (c > 0) {
      canvas.drawCircle(
        const Offset(50, 64),
        26,
        Paint()
          ..shader =
              RadialGradient(
                colors: [
                  Colors.black.withValues(alpha: 0.35 * c),
                  Colors.black.withValues(alpha: 0),
                ],
              ).createShader(
                Rect.fromCircle(center: const Offset(50, 64), radius: 26),
              ),
      );
    }
    // A highlight on the glass.
    canvas.drawPath(
      Path()
        ..moveTo(24, 40)
        ..quadraticBezierTo(26, 24, 40, 18),
      Paint()
        ..color = Colors.white.withValues(alpha: dark ? 0.25 : 0.8)
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 3,
    );

    // Filament: a soft glow, then the wire.
    final filament = _filament(broken: c > 0.2);
    if (g > 0) {
      canvas.drawPath(
        filament,
        Paint()
          ..color = _hot.withValues(alpha: 0.8 * g)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 5
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
      );
    }
    canvas.drawPath(
      filament,
      Paint()
        ..color = Color.lerp(
          ink.withValues(alpha: 0.7),
          const Color(0xFFFFF4C2),
          g,
        )!
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 1.4,
    );

    canvas.drawPath(
      _glass,
      Paint()
        ..color = outline
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );

    // Cracks, drawn as they spread.
    if (c > 0) {
      final crackPaint = Paint()
        ..color = ink.withValues(alpha: 0.9)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeJoin = StrokeJoin.miter;
      for (final path in _cracks) {
        for (final PathMetric m in path.computeMetrics()) {
          canvas.drawPath(m.extractPath(0, m.length * c), crackPaint);
        }
      }
      // The hole where the glass broke out.
      canvas.drawPath(
        Path()
          ..moveTo(62, 26)
          ..lineTo(70, 24)
          ..lineTo(73, 32)
          ..lineTo(66, 36)
          ..close(),
        Paint()
          ..color = ink.withValues(alpha: 0.5 * c)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );
    }

    // Shards falling away.
    final fall = lit ? 0.0 : ((t - 0.3) / 0.7).clamp(0.0, 1.0);
    if (fall > 0 && fall < 1) {
      for (final (start, vx, spin) in _shards) {
        final pos = start + Offset(vx * fall, -10 * fall + 120 * fall * fall);
        canvas.save();
        canvas.translate(pos.dx, pos.dy);
        canvas.rotate(spin * fall * pi);
        canvas.drawPath(
          Path()
            ..moveTo(-3, -2)
            ..lineTo(3, -3)
            ..lineTo(1, 3)
            ..close(),
          Paint()
            ..color = ink.withValues(alpha: 0.6 * (1 - fall))
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1,
        );
        canvas.restore();
      }
    }

    // Screw base.
    final metal = Paint()
      ..shader = const LinearGradient(
        colors: [Color(0xFF8A8F96), Color(0xFFD9DCE0), Color(0xFF7D8288)],
      ).createShader(const Rect.fromLTWH(34, 104, 32, 30));
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(34, 104, 32, 28),
        const Radius.circular(3),
      ),
      metal,
    );
    final thread = Paint()
      ..color = Colors.black.withValues(alpha: 0.35)
      ..strokeWidth = 1.2;
    for (var y = 110.0; y < 132; y += 5) {
      canvas.drawLine(Offset(35, y), Offset(65, y + 2), thread);
    }
    canvas.drawPath(
      Path()
        ..moveTo(40, 132)
        ..lineTo(60, 132)
        ..lineTo(54, 140)
        ..lineTo(46, 140)
        ..close(),
      Paint()..color = const Color(0xFF3E4247),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(BulbPainter old) =>
      old.t != t || old.lit != lit || old.ink != ink || old.dark != dark;
}
