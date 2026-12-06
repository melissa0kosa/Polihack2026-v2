import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../../app/theme.dart';

/// Which way a [PaperBubble]'s tail points: the question speaks from the
/// left, the answer replies from the right.
enum BubbleSide { left, right }

/// A speech bubble cut from crumpled paper, holding [child].
class PaperBubble extends StatelessWidget {
  const PaperBubble({
    super.key,
    required this.side,
    required this.child,
    this.seed = 1,
  });

  final BubbleSide side;
  final Widget child;

  /// Varies the creases, so two bubbles don't look stamped.
  final int seed;

  static const tail = 26.0;

  /// The paper's colour: cool grey for the question, warm for the answer.
  static Color paper(BuildContext context, BubbleSide side) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return switch ((side, dark)) {
      (BubbleSide.left, false) => const Color(0xFFECECE7),
      (BubbleSide.right, false) => const Color(0xFFF4E9D3),
      (BubbleSide.left, true) => const Color(0xFF34373C),
      (BubbleSide.right, true) => const Color(0xFF3D372C),
    };
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return CustomPaint(
      painter: _BubblePainter(
        side: side,
        paper: paper(context, side),
        edge: AppPalette.of(context).border,
        dark: dark,
        seed: seed,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(44, 32, 44, 32 + tail),
        child: child,
      ),
    );
  }
}

class _BubblePainter extends CustomPainter {
  _BubblePainter({
    required this.side,
    required this.paper,
    required this.edge,
    required this.dark,
    required this.seed,
  });

  final BubbleSide side;
  final Color paper;
  final Color edge;
  final bool dark;
  final int seed;

  Path _outline(Size size) {
    final r = Random(seed);
    double j(double by) => (r.nextDouble() - 0.5) * 2 * by;
    final w = size.width;
    final h = size.height - PaperBubble.tail;
    // A rounded body with a slightly uneven, hand-cut edge: points around
    // an ellipse-like rounded rectangle, joined by smooth curves.
    const n = 28;
    final pts = <Offset>[];
    for (var i = 0; i < n; i++) {
      final t = i / n * 2 * pi;
      // Superellipse: flatter sides than an ellipse, so text has room.
      final c = cos(t), s = sin(t);
      final x = c.sign * pow(c.abs(), 0.6) * (w / 2 - 4);
      final y = s.sign * pow(s.abs(), 0.6) * (h / 2 - 4);
      pts.add(Offset(w / 2 + x + j(2.5), h / 2 + y + j(2.5)));
    }
    final path = Path()
      ..moveTo(
        (pts.last.dx + pts.first.dx) / 2,
        (pts.last.dy + pts.first.dy) / 2,
      );
    for (var i = 0; i < n; i++) {
      final p = pts[i];
      final q = pts[(i + 1) % n];
      path.quadraticBezierTo(p.dx, p.dy, (p.dx + q.dx) / 2, (p.dy + q.dy) / 2);
    }
    path.close();
    // The tail, near the bottom corner on its side.
    final left = side == BubbleSide.left;
    final baseX = left ? w * 0.16 : w * 0.84;
    final dir = left ? 1.0 : -1.0;
    final tail = Path()
      ..moveTo(baseX - 18 * dir, h - 14)
      ..lineTo(baseX - 30 * dir, h + PaperBubble.tail - 2)
      ..lineTo(baseX + 26 * dir, h - 10)
      ..close();
    return Path.combine(PathOperation.union, path, tail);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width < 40 || size.height < 60) return;
    final outline = _outline(size);
    canvas.drawShadow(outline, Colors.black, 3, false);
    canvas.drawPath(outline, Paint()..color = paper);
    // Creases: faint light and dark lines, as on crumpled paper.
    canvas.save();
    canvas.clipPath(outline);
    final r = Random(seed * 31 + 7);
    final light = Paint()
      ..color = Colors.white.withValues(alpha: dark ? 0.05 : 0.55)
      ..strokeWidth = 1.2
      ..style = PaintingStyle.stroke;
    final shade = Paint()
      ..color = Colors.black.withValues(alpha: dark ? 0.22 : 0.05)
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke;
    for (var i = 0; i < 22; i++) {
      var p = Offset(r.nextDouble() * size.width, r.nextDouble() * size.height);
      final crease = Path()..moveTo(p.dx, p.dy);
      var angle = r.nextDouble() * pi;
      for (var k = 0; k < 3; k++) {
        angle += (r.nextDouble() - 0.5) * 1.2;
        final len = 30 + r.nextDouble() * 70;
        p = p + Offset(cos(angle) * len, sin(angle) * len);
        crease.lineTo(p.dx, p.dy);
      }
      canvas.drawPath(crease, i.isEven ? light : shade);
      canvas.drawPath(
        crease.shift(const Offset(0.8, 0.8)),
        i.isEven ? shade : light,
      );
    }
    canvas.restore();
    canvas.drawPath(
      outline,
      Paint()
        ..color = edge.withValues(alpha: 0.6)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(_BubblePainter old) =>
      old.side != side ||
      old.paper != paper ||
      old.edge != edge ||
      old.seed != seed ||
      old.dark != dark;
}
