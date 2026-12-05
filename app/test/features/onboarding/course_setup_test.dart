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
}
