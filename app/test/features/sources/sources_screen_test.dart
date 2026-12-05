import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/app/app.dart';
import 'package:study_app/features/sources/data/folder_picker.dart';
import 'package:study_app/features/sources/data/folder_survey.dart';
import 'package:study_app/features/sources/data/moodle_auth.dart';
import 'package:study_app/features/sources/data/sources_providers.dart';
import 'package:study_app/features/sources/data/watched_folders.dart';

class FakePicker implements FolderPicker {
  final results = <Object?>[];

  @override
  Future<String?> pickFolder() async {
    final next = results.removeAt(0);
    if (next is Exception) throw next;
    return next as String?;
  }
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  late Set<String> existing;
  late InMemoryWatchedFoldersService folders;
  late FakeMoodleAuthService moodle;
  late FakePicker picker;
  late FolderSurvey survey;

  setUp(() {
    existing = {r'C:\OneDrive\Algorithms', r'C:\OneDrive\Linear Algebra'};
    folders = InMemoryWatchedFoldersService(exists: existing.contains);
    moodle = FakeMoodleAuthService(delay: const Duration(milliseconds: 200));
    picker = FakePicker();
    survey = const FolderSurvey(lectures: 3);
  });
  tearDown(() async {
    await folders.dispose();
    await moodle.dispose();
  });

  Future<void> pumpSources(
    WidgetTester tester, {
    Size size = const Size(1200, 1400),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          watchedFoldersServiceProvider.overrideWithValue(folders),
          moodleAuthServiceProvider.overrideWithValue(moodle),
          folderPickerProvider.overrideWithValue(picker),
          folderSurveyorProvider.overrideWithValue((_) async => survey),
        ],
        child: const StudyApp(initialLocation: '/sources'),
      ),
    );
    await settle(tester);
  }

  Finder field(String label) => find.widgetWithText(TextFormField, label);

  Future<void> tapText(WidgetTester tester, String text) async {
    final finder = find.text(text).last;
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await settle(tester);
  }

  group('watched folders', () {
    testWidgets('empty state and preview banner', (tester) async {
      await pumpSources(tester);
      expect(find.text('No folders yet.'), findsOneWidget);
      expect(
        find.textContaining('Demo mode: nothing here connects'),
        findsOneWidget,
      );
      expect(find.textContaining('password “demo”'), findsOneWidget);
    });

    testWidgets('add a folder from the picker', (tester) async {
      picker.results.add(r'C:\OneDrive\Algorithms');
      await pumpSources(tester);
      await tapText(tester, 'Add folder');

      expect(find.text('Algorithms'), findsOneWidget);
      expect(find.text(r'C:\OneDrive\Algorithms'), findsOneWidget);
      expect(find.text('Watching · 0 lectures found'), findsOneWidget);
      expect(find.text('Found 3 lectures in Algorithms'), findsOneWidget);
      expect(find.text('No folders yet.'), findsNothing);
    });

    testWidgets('a folder without lectures says what it has', (tester) async {
      survey = const FolderSurvey(others: {'zip': 1, 'jpg': 2});
      picker.results.add(r'C:\OneDrive\Algorithms');
      await pumpSources(tester);
      await tapText(tester, 'Add folder');
      expect(
        find.textContaining('Watching Algorithms. No lectures found yet.'),
        findsOneWidget,
      );
      expect(
        find.textContaining('This folder has: 2 .jpg, 1 .zip.'),
        findsOneWidget,
      );
    });

    testWidgets('cancelling the picker changes nothing', (tester) async {
      picker.results.add(null);
      await pumpSources(tester);
      await tapText(tester, 'Add folder');
      expect(find.text('No folders yet.'), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('duplicate and picker failure show a message', (tester) async {
      picker.results
        ..add(r'C:\OneDrive\Algorithms')
        ..add(r'C:\OneDrive\Algorithms\')
        ..add(Exception('dialog crashed'));
      await pumpSources(tester);
      await tapText(tester, 'Add folder');
      await tapText(tester, 'Add folder');
      expect(find.text('This folder is already watched.'), findsOneWidget);

      await tapText(tester, 'Add folder');
      expect(find.text('The folder could not be added.'), findsOneWidget);
      expect(find.text('Algorithms'), findsOneWidget);
    });

    testWidgets('a folder that disappeared is flagged', (tester) async {
      await folders.addFolder(r'C:\OneDrive\Linear Algebra');
      existing.remove(r'C:\OneDrive\Linear Algebra');
      await pumpSources(tester);
      expect(
        find.text('Folder not found. It may have been moved or deleted.'),
        findsOneWidget,
      );
    });

    testWidgets('remove asks first; cancel keeps the folder', (tester) async {
      await folders.addFolder(r'C:\OneDrive\Algorithms');
      await pumpSources(tester);

      await tester.tap(find.byTooltip('Stop watching'));
      await settle(tester);
      expect(find.text('Stop watching “Algorithms”?'), findsOneWidget);
      await tapText(tester, 'Cancel');
      expect(find.text('Algorithms'), findsOneWidget);

      await tester.tap(find.byTooltip('Stop watching'));
      await settle(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Stop watching'));
      await settle(tester);
      expect(find.text('No folders yet.'), findsOneWidget);
      expect(find.text('Stopped watching Algorithms'), findsOneWidget);
    });
  });

  group('Moodle', () {
    testWidgets('validates the form before signing in', (tester) async {
      await pumpSources(tester);
      await tapText(tester, 'Sign in');
      expect(
        find.text('Enter your Moodle address, e.g. moodle.university.edu'),
        findsOneWidget,
      );
      expect(find.text('Enter your username'), findsOneWidget);
      expect(find.text('Enter your password'), findsOneWidget);

      await tester.enterText(field('Moodle address'), 'not a url');
      await tapText(tester, 'Sign in');
      expect(
        find.text('Enter your Moodle address, e.g. moodle.university.edu'),
        findsOneWidget,
      );
    });

    testWidgets('wrong password, then success, then disconnect', (
      tester,
    ) async {
      await pumpSources(tester);
      await tester.enterText(field('Moodle address'), 'moodle.uni.edu/');
      await tester.enterText(field('Username'), 'demo');
      await tester.enterText(field('Password'), 'wrong');
      await tester.tap(find.text('Sign in'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Signing in…'), findsOneWidget);
      await settle(tester);
      expect(find.text('Wrong username, password or key.'), findsOneWidget);

      await tester.enterText(field('Password'), 'demo');
      await tapText(tester, 'Sign in');
      expect(find.text('Connected to moodle.uni.edu'), findsOneWidget);
      expect(find.textContaining('Signed in as Demo Student'), findsOneWidget);

      await tapText(tester, 'Disconnect');
      expect(find.text('Disconnect Moodle?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Disconnect'));
      await settle(tester);
      expect(field('Moodle address'), findsOneWidget);
      // The password is not kept after signing in.
      expect(
        tester
            .widget<EditableText>(
              find.descendant(
                of: field('Password'),
                matching: find.byType(EditableText),
              ),
            )
            .controller
            .text,
        isEmpty,
      );
    });

    testWidgets('SSO site switches to a security key', (tester) async {
      await pumpSources(tester);
      await tester.enterText(field('Moodle address'), 'https://sso.uni.edu');
      await tester.enterText(field('Username'), 'demo');
      await tester.enterText(field('Password'), 'demo');
      await tapText(tester, 'Sign in');
      expect(find.textContaining('uses your university login'), findsOneWidget);

      await tapText(tester, 'Use a security key');
      expect(field('Security key'), findsOneWidget);
      expect(field('Password'), findsNothing);

      await tester.enterText(field('Security key'), 'k' * 32);
      await tapText(tester, 'Sign in');
      expect(find.text('Connected to sso.uni.edu'), findsOneWidget);
    });

    testWidgets('network and unknown site errors', (tester) async {
      await pumpSources(tester);
      await tester.enterText(field('Moodle address'), 'offline.uni.edu');
      await tester.enterText(field('Username'), 'demo');
      await tester.enterText(field('Password'), 'demo');
      await tapText(tester, 'Sign in');
      expect(
        find.text('No connection. Check your internet and try again.'),
        findsOneWidget,
      );

      await tester.enterText(field('Moodle address'), 'notmoodle.example.com');
      await tapText(tester, 'Sign in');
      expect(
        find.text('No Moodle site found at this address.'),
        findsOneWidget,
      );
    });
  });

  testWidgets('small window has no overflow', (tester) async {
    await folders.addFolder(r'C:\OneDrive\Algorithms');
    await pumpSources(tester, size: const Size(380, 800));
    expect(tester.takeException(), isNull);
    await tester.scrollUntilVisible(
      find.text('Sign in'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    expect(tester.takeException(), isNull);
  });
}
