import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/features/shell/page_width.dart';

Future<Rect> frameAt(WidgetTester tester, double width, PageKind kind) async {
  tester.view.physicalSize = Size(width, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: PageFrame(
          kind: kind,
          child: const SizedBox(
            key: Key('content'),
            width: double.infinity,
            height: 10,
          ),
        ),
      ),
    ),
  );
  return tester.getRect(find.byKey(const Key('content')));
}

void main() {
  test('side padding grows with the window', () {
    expect(pageSidePadding(400), 16);
    expect(pageSidePadding(900), 24);
    expect(pageSidePadding(1920), 40);
  });

  test('grid columns: as many as fit, from 1 to max', () {
    expect(gridColumns(100, minTileWidth: 200), 1);
    expect(gridColumns(416, minTileWidth: 200), 2);
    expect(gridColumns(1900, minTileWidth: 200), 6);
    expect(gridColumns(1900, minTileWidth: 200, max: 4), 4);
  });

  testWidgets('narrow window: the content fills it, minus the padding', (
    tester,
  ) async {
    final r = await frameAt(tester, 400, PageKind.wide);
    expect(r.left, 16);
    expect(r.width, 400 - 32);
  });

  testWidgets('wide window: each kind caps at its width, centred (#366)', (
    tester,
  ) async {
    for (final kind in PageKind.values) {
      final r = await frameAt(tester, 1920, kind);
      expect(r.width, kind.maxContentWidth, reason: '$kind');
      expect(r.center.dx, 960, reason: '$kind');
    }
    // A dashboard uses much more of a 1920 px window than the old 900 px.
    final wide = await frameAt(tester, 1920, PageKind.wide);
    expect(wide.width, greaterThan(1920 * 0.7));
  });
}
