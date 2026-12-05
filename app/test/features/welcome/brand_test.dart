import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/app/theme.dart';
import 'package:study_app/features/welcome/brand.dart';

void main() {
  final boundary = GlobalKey();

  Future<void> pumpLogo(WidgetTester tester, AppPalette palette) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          brightness: palette == AppPalette.dark
              ? Brightness.dark
              : Brightness.light,
          extensions: [palette],
        ),
        home: Center(
          child: RepaintBoundary(
            key: boundary,
            child: const BrandLogo(size: 240),
          ),
        ),
      ),
    );
  }

  /// RGBA of the logo's pixel at (x, y) in the mark's 120 × 108 units.
  Future<Color> pixel(WidgetTester tester, double x, double y) async {
    late Color colour;
    await tester.runAsync(() async {
      final render =
          boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await render.toImage();
      final data = (await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      final px = (x * 2).round(), py = (y * 2).round();
      final i = (py * image.width + px) * 4;
      colour = Color.fromARGB(
        data.getUint8(i + 3),
        data.getUint8(i),
        data.getUint8(i + 1),
        data.getUint8(i + 2),
      );
      image.dispose();
    });
    return colour;
  }

  for (final (name, palette) in [
    ('light', AppPalette.light),
    ('dark', AppPalette.dark),
  ]) {
    testWidgets('$name: spark and bulb in ink, rays in muted', (tester) async {
      await pumpLogo(tester, palette);
      expect(
        tester.getSize(find.byType(CustomPaint).last),
        const Size(240, 216),
      );
      expect(find.bySemanticsLabel('Sparq logo'), findsOneWidget);

      expect(await pixel(tester, 60, 47), palette.ink, reason: 'spark');
      expect(await pixel(tester, 60, 92), palette.ink, reason: 'base line');
      expect(await pixel(tester, 30, 47), palette.ink, reason: 'bulb side');
      expect(await pixel(tester, 60, 6), palette.muted, reason: 'top ray');
      expect((await pixel(tester, 2, 2)).a, 0, reason: 'transparent corner');
    });
  }

  testWidgets('the start block shows the Fredoka wordmark', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: const [AppPalette.light]),
        home: const Scaffold(body: Center(child: BrandBlock(logoSize: 88))),
      ),
    );
    final name = tester.widget<Text>(find.text(Brand.name));
    expect(name.style!.fontFamily, Brand.font);
    expect(name.style!.fontWeight, FontWeight.w500);
    expect(name.style!.color, AppPalette.light.ink);
    expect(find.text(Brand.slogan), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('repaints only when the colours change', () {
    const a = BrandMarkPainter(
      ink: Color(0xFF000000),
      rays: Color(0xFF777777),
      haloOpacity: 0.22,
    );
    expect(
      a.shouldRepaint(
        const BrandMarkPainter(
          ink: Color(0xFF000000),
          rays: Color(0xFF777777),
          haloOpacity: 0.22,
        ),
      ),
      isFalse,
    );
    expect(
      a.shouldRepaint(
        const BrandMarkPainter(
          ink: Color(0xFFFFFFFF),
          rays: Color(0xFF777777),
          haloOpacity: 0.45,
        ),
      ),
      isTrue,
    );
  });
}
