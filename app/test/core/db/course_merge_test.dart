import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/db/course_merge.dart';
import 'package:study_app/core/db/database.dart';

void main() {
  late AppDatabase db;
  late List<(String, String, bool)> calls;
  late List<String> log;
  Object? Function()? reply;
  Object? syncResult;

  CourseMerger merger() => CourseMerger(
    db,
    call: (target, source, dryRun) async {
      calls.add((target, source, dryRun));
      log.add(dryRun ? 'preview' : 'merge');
      return reply!();
    },
    sync: () async {
      log.add('sync');
      return syncResult;
    },
  );

  const counts = {
    'moved_lectures': 9,
    'removed_duplicates': 3,
    'kept_reviews': 41,
  };

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    calls = [];
    log = [];
    reply = () => counts;
    syncResult = Object();
  });
  tearDown(() => db.close());

  Future<void> course(String id, {String source = 'folder', String? folder}) =>
      db
          .into(db.courses)
          .insert(
            CoursesCompanion.insert(
              id: id,
              name: id,
              source: source,
              folderPath: Value(folder),
            ),
          );

  Future<CourseRow> row(String id) =>
      (db.select(db.courses)..where((c) => c.id.equals(id))).getSingle();

  test('preview is a dry run and returns the counts for the dialog', () async {
    final c = await merger().preview('a', 'b');
    expect(calls, [('a', 'b', true)]);
    expect(log, ['preview'], reason: 'no sync for a preview');
    expect((c.movedLectures, c.removedDuplicates, c.keptReviews), (9, 3, 41));
  });

  test('merge pushes first, merges, then pulls', () async {
    await course('a', source: 'moodle');
    await course('b');
    await merger().merge('a', 'b');
    expect(log, ['sync', 'merge', 'sync']);
    expect(calls.single, ('a', 'b', false));
  });

  test(
    'the merged course\'s folder on this device moves to the target',
    () async {
      await course('a', source: 'moodle');
      await course('b', folder: r'C:\Teams\ALG');
      await db
          .into(db.courseSources)
          .insert(
            CourseSourcesCompanion.insert(
              id: 's-b',
              courseId: 'b',
              kind: 'folder',
              name: 'Teams',
            ),
          );
      await merger().merge('a', 'b');

      expect((await row('a')).folderPath, r'C:\Teams\ALG');
      expect((await row('b')).folderPath, isNull);
      expect(
        (await row('a')).dirty,
        isFalse,
        reason: 'folder_path is local only',
      );
      final source = await db.select(db.courseSources).getSingle();
      expect(source.folderPath, r'C:\Teams\ALG');
      expect(source.dirty, isFalse);
    },
  );

  test('a target with its own folder keeps it', () async {
    await course('a', folder: r'C:\Teams\A');
    await course('b', folder: r'C:\Teams\B');
    await merger().merge('a', 'b');
    expect((await row('a')).folderPath, r'C:\Teams\A');
    expect((await row('b')).folderPath, isNull);
  });

  test('offline: nothing is merged', () async {
    syncResult = null;
    await expectLater(
      merger().merge('a', 'b'),
      throwsA(
        isA<MergeException>().having(
          (e) => e.code,
          'code',
          MergeErrorCode.offline,
        ),
      ),
    );
    expect(calls, isEmpty);
  });

  test('the same course is refused without asking the server', () async {
    await expectLater(
      merger().preview('a', 'a'),
      throwsA(
        isA<MergeException>().having(
          (e) => e.code,
          'code',
          MergeErrorCode.sameCourse,
        ),
      ),
    );
    expect(calls, isEmpty);
  });

  group('server errors', () {
    Future<MergeErrorCode> codeFor(Object error) async {
      reply = () => throw error;
      try {
        await merger().preview('a', 'b');
      } on MergeException catch (e) {
        return e.code;
      }
      fail('no error');
    }

    test('are mapped to codes the screen can show', () async {
      expect(
        await codeFor(
          Exception(
            'PostgrestException(message: course_not_found, code: P0002)',
          ),
        ),
        MergeErrorCode.courseNotFound,
      );
      expect(
        await codeFor(
          Exception('PostgrestException(message: same_course, code: 22023)'),
        ),
        MergeErrorCode.sameCourse,
      );
      expect(
        await codeFor(const SocketException('down')),
        MergeErrorCode.offline,
      );
      expect(await codeFor(Exception('boom')), MergeErrorCode.unknown);
    });

    test('an unexpected reply is an error, not a crash', () async {
      reply = () => 'ok';
      await expectLater(
        merger().preview('a', 'b'),
        throwsA(
          isA<MergeException>().having(
            (e) => e.code,
            'code',
            MergeErrorCode.unknown,
          ),
        ),
      );
      reply = () => {'moved_lectures': 'x'};
      await expectLater(
        merger().preview('a', 'b'),
        throwsA(
          isA<MergeException>().having(
            (e) => e.code,
            'code',
            MergeErrorCode.unknown,
          ),
        ),
      );
    });
  });
}
