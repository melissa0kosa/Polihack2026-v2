import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/app/theme.dart';
import 'package:study_app/core/updates/update_checker.dart';
import 'package:study_app/features/today/widgets/update_banner.dart';

const _update = AppUpdate(
  version: AppVersion(0, 1, 1),
  downloadUrl: 'https://github.com/melissa0kosa/Polihack2026-v2/releases/download/v0.1.1/Sparq-Setup-0.1.1.exe',
);

/// A checker that answers from memory.
class FakeChecker extends UpdateChecker {
  FakeChecker(this.update) : super(supported: false);

  AppUpdate? update;
  final skipped = <AppUpdate>[];

  @override
  Future<AppUpdate?> check() async => skipped.contains(update) ? null : update;

  @override
  Future<void> skip(AppUpdate update) async => skipped.add(update);
}

void main() {
  late FakeChecker checker;
  late List<Uri> opened;
  var browserWorks = true;

  setUp(() {
    checker = FakeChecker(_update);
    opened = [];
    browserWorks = true;
  });

  Future<void> pump(WidgetTester tester, {double width = 900}) async {
    tester.view.physicalSize = Size(width, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          updateCheckerProvider.overrideWithValue(checker),
          openInBrowserProvider.overrideWithValue((url) async {
            opened.add(url);
            return browserWorks;
          }),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: const Scaffold(body: UpdateBanner()),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a newer installer: the version, Download and Not now', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('Sparq 0.1.1 is available'), findsOneWidget);
    expect(find.text('Download'), findsOneWidget);
    expect(find.text('Not now'), findsOneWidget);
  });

  testWidgets('Download opens the installer in the browser', (tester) async {
    await pump(tester);
    await tester.tap(find.text('Download'));
    await tester.pumpAndSettle();
    expect(opened, [Uri.parse(_update.downloadUrl)]);
    expect(find.byType(SnackBar), findsNothing);
    expect(
      find.text('Sparq 0.1.1 is available'),
      findsOneWidget,
      reason: 'stays until the update is installed',
    );
  });

  testWidgets('no browser: a message with the link', (tester) async {
    browserWorks = false;
    await pump(tester);
    await tester.tap(find.text('Download'));
    await tester.pumpAndSettle();
    expect(find.textContaining("Couldn't open the browser"), findsOneWidget);
    expect(find.textContaining(_update.downloadUrl), findsOneWidget);
  });

  testWidgets('Not now hides it and remembers the version', (tester) async {
    await pump(tester);
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('update-banner')), findsNothing);
    expect(checker.skipped, [_update]);
  });

  testWidgets('no update: nothing at all', (tester) async {
    checker.update = null;
    await pump(tester);
    expect(find.byKey(const ValueKey('update-banner')), findsNothing);
  });

  testWidgets('narrow window: the buttons wrap, no overflow', (tester) async {
    await pump(tester, width: 320);
    expect(tester.takeException(), isNull);
    expect(find.text('Download'), findsOneWidget);
  });
}
