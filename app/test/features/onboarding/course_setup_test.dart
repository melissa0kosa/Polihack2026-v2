import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/onboarding/subject_matcher.dart';
import 'package:study_app/features/onboarding/data/course_setup.dart';
import 'package:study_app/features/sources/data/watched_folders.dart';

void main() {
  late InMemoryWatchedFoldersService folders;
  late List<String> processed;
  late AppCourseSetup setup;

  setUp(() {
    folders = InMemoryWatchedFoldersService(
      exists: {r'C:\Teams\Algorithms', r'C:\Teams\Other'}.contains,
    );
    processed = [];
    setup = AppCourseSetup(
      finder: (s) async => const [],
      folders: folders,
      processMoodleCourse: (id) async => processed.add(id),
    );
  });
  tearDown(() => folders.dispose());

  test('a Moodle course is chosen for processing', () async {
    final id = await setup.start(
      const MatchCandidate(
        source: MatchSource.moodle,
        name: 'Algorithms',
        courseId: 'm1',
      ),
    );
    expect(id, 'm1');
    expect(processed, ['m1']);
  });

  test('a watched folder course is used as it is', () async {
    final id = await setup.start(
      const MatchCandidate(
        source: MatchSource.folder,
        name: 'Algorithms',
        courseId: 'f1',
      ),
    );
    expect(id, 'f1');
    expect(processed, isEmpty);
  });

  test('a synced folder is watched and becomes the course', () async {
    final id = await setup.start(
      const MatchCandidate(
        source: MatchSource.syncedFolder,
        name: 'Algorithms',
        path: r'C:\Teams\Algorithms\',
      ),
    );
    final watched = await folders.watchFolders().first;
    expect(watched.single.id, id);
    expect(watched.single.path, r'C:\Teams\Algorithms');

    // Picking it again (already watched) returns the same course.
    expect(await setup.startFolder(r'c:\teams\algorithms'), id);
  });

  test('folders that cannot be watched report why', () async {
    await expectLater(
      setup.startFolder(r'C:\Nope'),
      throwsA(
        isA<FolderException>().having(
          (e) => e.code,
          'code',
          FolderErrorCode.notFound,
        ),
      ),
    );
  });
  test(
    'a folder of synced Teams libraries becomes one course per library (#148)',
    () async {
      final teams = _SplittingFolders(
        libraries: {
          r'C:\Teams': [r'C:\Teams\Algorithms', r'C:\Teams\Other'],
        },
        exists: {
          r'C:\Teams',
          r'C:\Teams\Algorithms',
          r'C:\Teams\Other',
        }.contains,
      );
      addTearDown(teams.dispose);
      final split = AppCourseSetup(
        finder: (s) async => const [],
        folders: teams,
        processMoodleCourse: (id) async {},
      );

      await expectLater(
        split.startFolder(r'C:\Teams'),
        throwsA(
          isA<FolderSplitException>()
              .having((e) => e.courseCount, 'courseCount', 2)
              .having((e) => e.message, 'message', contains('Added 2 courses')),
        ),
      );
      expect((await teams.watchFolders().first).map((f) => f.name), [
        'Algorithms',
        'Other',
      ]);
    },
  );
}

/// Like the folder watcher (#148): a folder holding synced libraries becomes
/// one watched folder per library.
class _SplittingFolders extends InMemoryWatchedFoldersService {
  _SplittingFolders({required this.libraries, super.exists});

  final Map<String, List<String>> libraries;

  @override
  Future<void> addFolder(String path) async {
    final children = libraries[normalizeFolderPath(path)];
    if (children == null) return super.addFolder(path);
    for (final child in children) {
      await super.addFolder(child);
    }
  }
}
