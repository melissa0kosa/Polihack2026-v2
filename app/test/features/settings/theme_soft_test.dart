import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/app/theme.dart';
import 'package:study_app/app/theme_soft.dart';

void main() {
  test('cards use the soft border in light and dark', () {
    for (final theme in [AppTheme.light, AppTheme.dark]) {
      expect(theme.cardTheme.shape, isA<SoftBorder>());
      final shape = theme.cardTheme.shape! as SoftBorder;
      final soft = Soft.colors(theme.brightness);
      expect(shape.highlight, soft.highlight);
      expect(shape.shade, soft.shade);
    }
  });

  test('dark mode keeps the highlight faint', () {
    expect(Soft.colors(Brightness.dark).highlight.a, lessThan(0.1));
    expect(Soft.colors(Brightness.light).highlight.a, greaterThan(0.5));
  });

  test('soft border keeps its colours through copyWith and scale', () {
    const b = SoftBorder(highlight: Colors.white, shade: Colors.black);
    final c = b.copyWith(side: const BorderSide(color: Colors.red));
    expect(
      (c.highlight, c.shade, c.side.color),
      (Colors.white, Colors.black, Colors.red),
    );
    expect(b.scale(2).depth, 8);
    expect(b, const SoftBorder(highlight: Colors.white, shade: Colors.black));
  });

  testWidgets('a card paints with it without errors', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: const Scaffold(
          body: Center(child: Card(child: SizedBox(width: 100, height: 60))),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  });
}
