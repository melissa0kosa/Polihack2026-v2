import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/app/app.dart';
import 'package:study_app/core/models/course.dart';
import 'package:study_app/core/models/lecture.dart';
import 'package:study_app/core/storage/file_upload_settings.dart';
import 'package:study_app/features/courses/data/courses_providers.dart';
import 'package:study_app/features/courses/data/in_memory_courses_repository.dart';
import 'package:study_app/features/courses/data/lecture_files.dart';
import 'package:study_app/features/courses/widgets/cloud_file_marker.dart';

const course = Course(id: 'c', name: 'Algorithms');

Lecture lecture(int i) => Lecture(
  id: 'l$i',
  courseId: 'c',
  sourceFileId: 'f$i',
  title: 'Lecture $i',
  orderIndex: i,
  status: LectureStatus.pending,
  outputLanguage: 'en',
);

/// Lecture files whose states are set per source file and whose opening is
/// recorded.
class FakeFiles {
  final states = <String, StreamController<CloudFileState>>{};
  Object? openError;
  bool launches = true;
  final launched = <String>[];
  Completer<void>? download;

  StreamController<CloudFileState> state(String id) =>
      states.putIfAbsent(id, StreamController<CloudFileState>.broadcast);

  LectureFiles get files => LectureFiles(
    watchState: (id) => state(id).stream,
    localPath: (lectureId) async {
      await download?.future;
      if (openError case final e?) throw e;
      return 'C:/files/$lectureId.pdf';
    },
    launch: (path) async {
      launched.add(path);
      return launches;
    },
  );
}

class FakeSettings implements FileUploadSettings {
  FakeSettings(this.enabled);

  bool enabled;
  final _changes = StreamController<bool>.broadcast();
  bool failSave = false;

  @override
  Future<bool> load() async => enabled;

  @override
  Future<void> save({required bool enabled}) async {
    if (failSave) throw Exception('disk full');
    this.enabled = enabled;
    _changes.add(enabled);
  }

  @override
  Stream<bool> watch() async* {
    yield enabled;
    yield* _changes.stream;
  }

  @override
  Future<void> dispose() => _changes.close();
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  late InMemoryCoursesRepository repo;
  late FakeFiles fake;

  setUp(() {
    repo = InMemoryCoursesRepository(
      courses: const [course],
      lectures: [lecture(0), lecture(1)],
    );
    fake = FakeFiles();
  });
  tearDown(() => repo.dispose());

  Future<void> pumpAt(
    WidgetTester tester,
    String location, {
    bool withFiles = true,
    List<Object> extra = const [],
  }) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          coursesRepositoryProvider.overrideWithValue(repo),
          if (withFiles) lectureFilesProvider.overrideWithValue(fake.files),
          ...extra,
        ].cast(),
        child: StudyApp(initialLocation: location),
      ),
    );
    await settle(tester);
  }

  group('LectureFiles.open', () {
    test('opens the local path and gives no message', () async {
      expect(await fake.files.open('l0'), isNull);
      expect(fake.launched, ['C:/files/l0.pdf']);
    });

    test('says why a file could not be given', () async {
      for (final error in FileOpenError.values) {
        fake.openError = FileOpenException(error);
        expect(await fake.files.open('l0'), fileOpenErrorText(error));
      }
      expect(fake.launched, isEmpty);
    });

    test('an unexpected error or no app to open it gives a message', () async {
      fake.openError = StateError('boom');
      expect(
        await fake.files.open('l0'),
        'Could not open the file. Try again.',
      );
      fake
        ..openError = null
        ..launches = false;
      expect(
        await fake.files.open('l0'),
        'No app on this computer could open the file.',
      );
    });

    test('every state and error has its own text', () {
      expect(
        CloudFileState.values.map((s) => cloudFileLook(s).$2).toSet(),
        hasLength(CloudFileState.values.length),
      );
      expect(
        FileOpenError.values.map(fileOpenErrorText).toSet(),
        hasLength(FileOpenError.values.length),
      );
    });
  });

  testWidgets('each lecture row shows where its file is, live', (tester) async {
    await pumpAt(tester, '/courses/c');
    // Nothing before the first state arrives.
    expect(
      find.descendant(
        of: find.byType(CloudFileMarker),
        matching: find.byType(Tooltip),
      ),
      findsNothing,
    );

    fake.state('f0').add(CloudFileState.uploading);
    fake.state('f1').add(CloudFileState.notOnThisDevice);
    await settle(tester);
    expect(find.byKey(const ValueKey('cloud-f0-uploading')), findsOneWidget);
    expect(find.byTooltip('Uploading to the cloud'), findsOneWidget);
    expect(find.byTooltip('Only on another device'), findsOneWidget);

    fake.state('f0').add(CloudFileState.failed);
    await settle(tester);
    final icon = tester.widget<Icon>(
      find.byKey(const ValueKey('cloud-f0-failed')),
    );
    final context = tester.element(find.byType(Scaffold).first);
    expect(icon.color, Theme.of(context).colorScheme.error);
    expect(
      find.byTooltip('Upload failed: it tries again by itself'),
      findsOneWidget,
    );

    fake.state('f0').add(CloudFileState.inCloud);
    await settle(tester);
    expect(
      find.byTooltip('In the cloud: opens on all your devices'),
      findsOneWidget,
    );
  });

  testWidgets('no marker and no Open file without lecture files (demo)', (
    tester,
  ) async {
    await pumpAt(tester, '/courses/c', withFiles: false);
    expect(find.byType(CloudFileMarker), findsNWidgets(2));
    expect(
      find.descendant(
        of: find.byType(CloudFileMarker),
        matching: find.byType(Tooltip),
      ),
      findsNothing,
    );

    await tester.tap(find.text('Lecture 0'));
    await settle(tester);
    expect(find.text('Open file'), findsNothing);
  });

  testWidgets('Open file opens the lecture file', (tester) async {
    await pumpAt(tester, '/courses/c/lectures/l0');
    fake.download = Completer();
    await tester.tap(find.text('Open file'));
    await tester.pump();
    // Downloading: the button waits and cannot be pressed twice.
    expect(find.text('Opening…'), findsOneWidget);
    fake.download!.complete();
    await settle(tester);
    expect(fake.launched, ['C:/files/l0.pdf']);
    expect(find.text('Open file'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('Open file says why when the file cannot be opened', (
    tester,
  ) async {
    await pumpAt(tester, '/courses/c/lectures/l0');
    fake.openError = const FileOpenException(FileOpenError.notInCloud);
    await tester.tap(find.text('Open file'));
    await settle(tester);
    expect(
      find.text('The file is on another device and not in the cloud yet.'),
      findsOneWidget,
    );
    expect(fake.launched, isEmpty);
  });

  testWidgets('narrow window: Open file is an icon that fits', (tester) async {
    tester.view.physicalSize = const Size(700, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          coursesRepositoryProvider.overrideWithValue(repo),
          lectureFilesProvider.overrideWithValue(fake.files),
        ].cast(),
        child: const StudyApp(initialLocation: '/courses/c/lectures/l0'),
      ),
    );
    await settle(tester);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('Open file'));
    await settle(tester);
    expect(fake.launched, ['C:/files/l0.pdf']);
  });

  group('Account upload switch', () {
    Finder upload() => find.widgetWithText(
      SwitchListTile,
      'Upload lecture files to the cloud',
    );

    Future<void> showSwitch(WidgetTester tester, FakeSettings settings) async {
      await pumpAt(
        tester,
        '/settings/account',
        extra: [fileUploadSettingsProvider.overrideWithValue(settings)],
      );
      await tester.scrollUntilVisible(
        upload(),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await settle(tester);
    }

    testWidgets('shows the saved value and saves a change', (tester) async {
      final settings = FakeSettings(true);
      await showSwitch(tester, settings);
      expect(tester.widget<SwitchListTile>(upload()).value, isTrue);

      await tester.tap(upload());
      await settle(tester);
      expect(settings.enabled, isFalse);
      expect(tester.widget<SwitchListTile>(upload()).value, isFalse);
      expect(
        find.text('Off on this device: its lecture files open only here.'),
        findsOneWidget,
      );
    });

    testWidgets('a failed save says so and keeps the value', (tester) async {
      final settings = FakeSettings(false)..failSave = true;
      await showSwitch(tester, settings);
      await tester.tap(upload());
      await settle(tester);
      expect(find.text('Could not save. Try again.'), findsOneWidget);
      expect(tester.widget<SwitchListTile>(upload()).value, isFalse);
    });
  });
}
