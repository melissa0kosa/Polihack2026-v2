import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// A card with a globe light bulb hanging into it from above.
///
/// With a [bay] (an empty strip on the card's left) the bulb hangs down
/// inside it until just above [anchor] (the form's main button), and moves
/// when the form grows or shrinks. Without one (narrow windows) it hangs
/// over the card's top edge.
///
/// While [lit] is true the bulb glows and lights the card and the wall, and
/// the card casts a shadow away from it. When [lit] turns false (a password
/// is being typed) it switches off.
class BulbCard extends StatefulWidget {
  const BulbCard({
    super.key,
    required this.lit,
    required this.child,
    this.bay = 0,
    this.anchor,
  });

  final ValueListenable<bool> lit;
  final Widget child;
  final double bay;
  final GlobalKey? anchor;

  /// Room above the card for the bulb when it hangs over the edge.
  static const _overTop = 132.0;

  @override
  State<BulbCard> createState() => _BulbCardState();
}

class _BulbCardState extends State<BulbCard>
    with SingleTickerProviderStateMixin {
  final _cardKey = GlobalKey();

  /// Top of [BulbCard.anchor] in the card's coordinates, once measured.
  double? _anchorTop;

  late final _light = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 520),
    reverseDuration: const Duration(milliseconds: 170),
    value: widget.lit.value ? 1 : 0,
  );
  late final _curve = CurvedAnimation(
    parent: _light,
    curve: const _Flicker(),
    reverseCurve: Curves.easeIn,
  );

  @override
  void initState() {
    super.initState();
    widget.lit.addListener(_onLit);
  }

  @override
  void didUpdateWidget(BulbCard old) {
    super.didUpdateWidget(old);
    if (old.lit != widget.lit) {
      old.lit.removeListener(_onLit);
      widget.lit.addListener(_onLit);
      _onLit();
    }
  }

  void _onLit() {
    // "Reduce motion": switch instantly, no flicker.
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _light.value = widget.lit.value ? 1 : 0;
    } else if (widget.lit.value) {
      _light.forward();
    } else {
      _light.reverse();
    }
  }

  void _measureSoon() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted) return;
    final card = _cardKey.currentContext?.findRenderObject();
    final anchor = widget.anchor?.currentContext?.findRenderObject();
    if (card is! RenderBox || anchor is! RenderBox) return;
    if (!card.hasSize || !anchor.hasSize) return;
    final top = anchor.localToGlobal(Offset.zero, ancestor: card).dy;
    if (top != _anchorTop) setState(() => _anchorTop = top);
  });

  @override
  void dispose() {
    widget.lit.removeListener(_onLit);
    _curve.dispose();
    _light.dispose();
    super.dispose();
  }

  Widget _decor(Widget painter) =>
      IgnorePointer(child: ExcludeSemantics(child: painter));

  @override
  Widget build(BuildContext context) {
    _measureSoon();
    final inBay = widget.bay > 0;
    final radius = BorderRadius.circular(10);
    final cardTop = inBay ? 0.0 : BulbCard._overTop;
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    return LayoutBuilder(
      builder: (context, box) {
        final bulb = _Bulb.forWidth(inBay ? widget.bay : box.maxWidth, inBay);
        final x = inBay
            ? widget.bay / 2
            : (box.maxWidth * 0.2).clamp(56.0, 140.0);
        // Glass centre: just above the button in the bay, otherwise over the
        // card's top edge.
        final targetY = inBay
            ? ((_anchorTop ?? 260) - 14 - bulb.r).clamp(bulb.r + 120, 2000.0)
            : BulbCard._overTop + 4;

        return TweenAnimationBuilder<double>(
          tween: Tween(end: targetY),
          duration: reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 420),
          curve: Curves.easeOutBack,
          builder: (context, y, _) => AnimatedBuilder(
            animation: _curve,
            // The form is built once, not on every animation frame.
            child: widget.child,
            builder: (context, child) {
              final t = _curve.value.clamp(0.0, 1.0);
              final glass = Offset(x, y);
              final onCard = glass.translate(0, -cardTop);
              return Stack(
                clipBehavior: Clip.none,
                children: [
                  // Light on the wall around the card.
                  Positioned.fill(
                    child: _decor(
                      CustomPaint(painter: _WallLightPainter(t, glass)),
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.only(top: cardTop),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: radius,
                        boxShadow: [
                          // Soft ambient shadow, there even in the dark.
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.14),
                            blurRadius: 18,
                            spreadRadius: -6,
                            offset: const Offset(0, 6),
                          ),
                          // Cast shadow, away from the bulb on the left.
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.28 * t),
                            blurRadius: 36,
                            spreadRadius: -8,
                            offset: Offset(18 * t, 28 * t),
                          ),
                        ],
                      ),
                      child:
                          NotificationListener<SizeChangedLayoutNotification>(
                            onNotification: (_) {
                              _measureSoon();
                              return false;
                            },
                            child: SizeChangedLayoutNotifier(
                              child: Stack(
                                key: _cardKey,
                                children: [
                                  child!,
                                  Positioned.fill(
                                    child: _decor(
                                      ClipRRect(
                                        borderRadius: radius,
                                        child: CustomPaint(
                                          painter: _CardLightPainter(
                                            t,
                                            onCard,
                                            bulb,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                    ),
                  ),
                  Positioned.fill(
                    child: _decor(
                      CustomPaint(painter: _BulbPainter(t, glass, bulb)),
                    ),
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }
}

/// Sizes of the bulb's parts; [r] is the globe's radius.
class _Bulb {
  const _Bulb(this.r);

  factory _Bulb.forWidth(double width, bool inBay) =>
      _Bulb(inBay ? (width * 0.27).clamp(32.0, 46.0) : 34);

  final double r;

  double get collarH => r * 0.24;
  double get collarW => r * 0.62;
  double get socketH => r * 0.95;
  double get socketW => r * 0.56;
  double get capH => r * 0.30;

  /// Top of the collar, above the globe.
  double collarTop(Offset g) => g.dy - r * 0.9 - collarH;
  double socketTop(Offset g) => collarTop(g) - socketH;
  double capTop(Offset g) => socketTop(g) - capH;
}

/// Switching on: a quick flicker, then steady.
class _Flicker extends Curve {
  const _Flicker();

  @override
  double transformInternal(double t) {
    if (t < 0.10) return t / 0.10 * 0.75;
    if (t < 0.20) return 0.12;
    if (t < 0.32) return 0.85;
    if (t < 0.42) return 0.35;
    return 0.35 + (t - 0.42) / 0.58 * 0.65;
  }
}

// Light colours, from the hot centre out.
const _hot = Color(0xFFFFF4D6);
const _warm = Color(0xFFFFD98A);
const _amber = Color(0xFFF6B85A);
const _bakelite = Color(0xFF1C1C1F);

Paint _blurred(double sigma) =>
    Paint()..maskFilter = MaskFilter.blur(BlurStyle.normal, sigma);

Shader _radial(
  Offset c,
  double radius,
  List<Color> colors,
  List<double> stops,
) => RadialGradient(
  colors: colors,
  stops: stops,
).createShader(Rect.fromCircle(center: c, radius: radius));

class _WallLightPainter extends CustomPainter {
  _WallLightPainter(this.t, this.glass);

  final double t;
  final Offset glass;

  @override
  void paint(Canvas canvas, Size size) {
    if (t <= 0) return;
    const reach = 620.0;
    canvas.drawCircle(
      glass,
      reach,
      Paint()
        ..shader = _radial(
          glass,
          reach,
          [
            _warm.withValues(alpha: 0.40 * t),
            _amber.withValues(alpha: 0.16 * t),
            _amber.withValues(alpha: 0.05 * t),
            _amber.withValues(alpha: 0),
          ],
          const [0, 0.15, 0.45, 1],
        ),
    );
  }

  @override
  bool shouldRepaint(_WallLightPainter old) => old.t != t || old.glass != glass;
}

/// Light and shadow on the card itself.
class _CardLightPainter extends CustomPainter {
  _CardLightPainter(this.t, this.glass, this.bulb);

  final double t;

  /// Centre of the globe in the card's coordinates.
  final Offset glass;
  final _Bulb bulb;

  @override
  void paint(Canvas canvas, Size size) {
    _hangingShadow(canvas);
    if (t <= 0) return;
    final far = size.width * 1.1;

    // The side away from the bulb falls into shade.
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = LinearGradient(
          colors: [
            Colors.transparent,
            Colors.black.withValues(alpha: 0.12 * t),
          ],
          stops: const [0.45, 1],
        ).createShader(Offset.zero & size),
    );

    // Light, in layers: a wide amber wash, a warm middle and a hot core.
    for (final (radius, alpha, color) in [
      (far, 0.16, _amber),
      (far * 0.55, 0.20, _warm),
      (bulb.r * 2.6, 0.32, _hot),
    ]) {
      canvas.drawCircle(
        glass,
        radius,
        Paint()
          ..shader = _radial(
            glass,
            radius,
            [
              color.withValues(alpha: alpha * t),
              color.withValues(alpha: alpha * 0.4 * t),
              color.withValues(alpha: 0),
            ],
            const [0, 0.45, 1],
          ),
      );
    }

    // A soft pool of light on the card below the globe.
    final pool = Rect.fromCenter(
      center: glass.translate(0, bulb.r * 1.6),
      width: bulb.r * 5,
      height: bulb.r * 1.6,
    );
    canvas.drawOval(
      pool,
      _blurred(14)..color = _warm.withValues(alpha: 0.22 * t),
    );
  }

  /// The cord and socket's soft shadow on the card, from the room's light
  /// on the left. Fainter when the bulb is on.
  void _hangingShadow(Canvas canvas) {
    final shadow = _blurred(3.5)
      ..color = Colors.black.withValues(alpha: 0.26 - 0.10 * t);
    const offset = Offset(9, 5);
    final g = glass + offset;
    canvas.drawRect(
      Rect.fromLTRB(g.dx - 1.6, -10, g.dx + 1.6, bulb.capTop(g)),
      shadow,
    );
    canvas.drawRRect(
      RRect.fromLTRBR(
        g.dx - bulb.socketW / 2,
        bulb.capTop(g),
        g.dx + bulb.socketW / 2,
        bulb.collarTop(g) + bulb.collarH,
        const Radius.circular(4),
      ),
      shadow,
    );
    canvas.drawCircle(
      g + const Offset(4, 3),
      bulb.r,
      _blurred(10)..color = Colors.black.withValues(alpha: 0.16 - 0.10 * t),
    );
  }

  @override
  bool shouldRepaint(_CardLightPainter old) =>
      old.t != t || old.glass != glass || old.bulb.r != bulb.r;
}

/// A globe bulb on a black socket with a brass collar, after a photo of
/// hanging Edison globes: simplified, not photo-real.
class _BulbPainter extends CustomPainter {
  _BulbPainter(this.t, this.g, this.b);

  /// 0 = off, 1 = fully lit.
  final double t;

  /// Centre of the globe.
  final Offset g;
  final _Bulb b;

  @override
  void paint(Canvas canvas, Size size) {
    _cord(canvas);
    if (t > 0) {
      // Bloom around the globe.
      final bloom = b.r * 2.8;
      canvas.drawCircle(
        g,
        bloom,
        Paint()
          ..shader = _radial(
            g,
            bloom,
            [
              _hot.withValues(alpha: 0.65 * t),
              _warm.withValues(alpha: 0.30 * t),
              _amber.withValues(alpha: 0),
            ],
            const [0, 0.4, 1],
          ),
      );
    }
    _globe(canvas);
    _filament(canvas);
    _glassShine(canvas);
    _socket(canvas);
  }

  void _cord(Canvas canvas) {
    final top = Offset(g.dx, -2000);
    final bottom = Offset(g.dx, b.capTop(g) + 2);
    canvas.drawLine(
      top,
      bottom,
      Paint()
        ..color = _bakelite
        ..strokeWidth = 3.2,
    );
    canvas.drawLine(
      top.translate(-0.7, 0),
      bottom.translate(-0.7, 0),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.14 + 0.22 * t)
        ..strokeWidth = 0.8,
    );
  }

  void _globe(Canvas canvas) {
    final rect = Rect.fromCircle(center: g, radius: b.r);
    // Off: amber-tinted clear glass. On: warm, brightest at the filament.
    canvas.drawCircle(
      g,
      b.r,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(0, 0.05),
          colors: [
            Color.lerp(const Color(0x1AFFF3D9), _hot, t)!,
            Color.lerp(const Color(0x26F3DDB0), _warm, t)!,
            Color.lerp(
              const Color(0x40E2C38A),
              _amber.withValues(alpha: 0.95),
              t,
            )!,
            Color.lerp(const Color(0x8CC9A266), const Color(0xF0D9963E), t)!,
          ],
          stops: const [0, 0.3, 0.75, 1],
        ).createShader(rect),
    );
    // Rim.
    canvas.drawCircle(
      g,
      b.r,
      Paint()
        ..color = Color.lerp(
          const Color(0x99D8BE8C),
          const Color(0xCCC98B35),
          t,
        )!
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4,
    );
  }

  void _filament(Canvas canvas) {
    // A vertical LED filament: a narrow loop from the neck to the middle.
    final top = Offset(g.dx, g.dy - b.r * 0.82);
    final tip = Offset(g.dx, g.dy + b.r * 0.12);
    final w = b.r * 0.13;
    final loop = Path()
      ..moveTo(top.dx - w * 0.4, top.dy)
      ..cubicTo(
        top.dx - w * 1.4,
        g.dy - b.r * 0.3,
        tip.dx - w,
        tip.dy,
        tip.dx,
        tip.dy,
      )
      ..cubicTo(
        tip.dx + w,
        tip.dy,
        top.dx + w * 1.4,
        g.dy - b.r * 0.3,
        top.dx + w * 0.4,
        top.dy,
      );
    // Glass stem holding it.
    canvas.drawLine(
      top.translate(0, -b.r * 0.08),
      top.translate(0, b.r * 0.12),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.35)
        ..strokeWidth = 2,
    );
    if (t > 0) {
      canvas.drawPath(
        loop,
        _blurred(b.r * 0.14)
          ..color = const Color(0xFFFFB347).withValues(alpha: 0.95 * t)
          ..style = PaintingStyle.stroke
          ..strokeWidth = b.r * 0.22,
      );
      // White-hot centre.
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(g.dx, g.dy - b.r * 0.28),
          width: b.r * 0.55,
          height: b.r * 1.1,
        ),
        _blurred(b.r * 0.2)..color = Colors.white.withValues(alpha: 0.9 * t),
      );
    }
    canvas.drawPath(
      loop,
      Paint()
        ..color = Color.lerp(
          const Color(0xFFB08A55),
          const Color(0xFFFFF6DA),
          t,
        )!
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.3
        ..strokeCap = StrokeCap.round,
    );
  }

  void _glassShine(Canvas canvas) {
    // A curved reflection on the upper left and a dimmer one lower right.
    canvas.drawArc(
      Rect.fromCircle(center: g, radius: b.r * 0.78),
      3.4,
      0.9,
      false,
      _blurred(1)
        ..color = Colors.white.withValues(alpha: 0.75)
        ..style = PaintingStyle.stroke
        ..strokeWidth = b.r * 0.1
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawArc(
      Rect.fromCircle(center: g, radius: b.r * 0.86),
      0.25,
      0.7,
      false,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.22)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round,
    );
  }

  void _socket(Canvas canvas) {
    LinearGradient cylinder(List<Color> c) =>
        LinearGradient(colors: c, stops: const [0, 0.3, 0.45, 0.72, 1]);
    final lit = 0.35 * t;

    // Brass collar where the glass meets the socket.
    final collar = Rect.fromLTWH(
      g.dx - b.collarW / 2,
      b.collarTop(g),
      b.collarW,
      b.collarH + b.r * 0.12,
    );
    canvas.drawRect(
      collar,
      Paint()
        ..shader = cylinder([
          const Color(0xFF5E4718),
          const Color(0xFF9C7A35),
          Color.lerp(const Color(0xFFD9B865), const Color(0xFFFFE6A3), t)!,
          const Color(0xFF8E6D2C),
          const Color(0xFF4A3712),
        ]).createShader(collar),
    );

    // Black socket body with a ring at the top and faint ribs.
    final body = Rect.fromLTWH(
      g.dx - b.socketW / 2,
      b.socketTop(g),
      b.socketW,
      b.socketH,
    );
    final bodyShader = cylinder([
      _bakelite,
      const Color(0xFF2E2E33),
      Color.lerp(const Color(0xFF55565D), const Color(0xFF7A6A50), lit)!,
      const Color(0xFF2A2A2F),
      const Color(0xFF111113),
    ]).createShader(body);
    canvas.drawRRect(
      RRect.fromRectAndRadius(body, const Radius.circular(3)),
      Paint()..shader = bodyShader,
    );
    final ribs = Paint()
      ..color = Colors.black.withValues(alpha: 0.35)
      ..strokeWidth = 1;
    for (var i = 1; i < 4; i++) {
      final x = body.left + body.width * i / 4;
      canvas.drawLine(
        Offset(x, body.top + b.socketH * 0.25),
        Offset(x, body.bottom - 2),
        ribs,
      );
    }
    final ring = Rect.fromLTWH(
      g.dx - b.socketW * 0.68,
      body.top,
      b.socketW * 1.36,
      b.socketH * 0.16,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(ring, const Radius.circular(2)),
      Paint()..shader = bodyShader,
    );

    // Cap where the cord enters.
    final cap = Path()
      ..moveTo(g.dx - b.socketW * 0.18, b.capTop(g))
      ..lineTo(g.dx + b.socketW * 0.18, b.capTop(g))
      ..lineTo(g.dx + b.socketW * 0.36, body.top)
      ..lineTo(g.dx - b.socketW * 0.36, body.top)
      ..close();
    canvas.drawPath(cap, Paint()..shader = bodyShader);
  }

  @override
  bool shouldRepaint(_BulbPainter old) =>
      old.t != t || old.g != g || old.b.r != b.r;
}
