import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/core/moodle/moodle_sync.dart';
import 'package:study_app/core/sync/resync.dart';
import 'package:study_app/core/watcher/folder_watcher.dart';
import 'package:study_app/core/watcher/lecture_retry.dart';
import 'package:study_app/features/sources/data/moodle_auth.dart';

void main() {
  late AppDatabase db;
  late Directory dir;
  late ResyncService resync;

  // What the fakes did, and what they do next.
  late List<String> calls;
  late List<String> prioritized;
  Future<void> Function()? onScan;
  MoodleSyncResult moodleResult = const MoodleSyncResult(courses: 1);
  var cloudOk = true;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    dir = Directory.systemTemp.createTempSync('resync');
    calls = [];
    prioritized = [];
    onScan = null;
    moodleResult = const MoodleSyncResult(courses: 1);
    cloudOk = true;
    resync = ResyncService(
      db: db,
      scanFolder: (id) async {
        calls.add('scan $id');
        await onScan?.call();
        return 0;
      },
      rescanFile: (id, path) async {
        calls.add('file $id ${path.split(Platform.pathSeparator).last}');
        await onScan?.call();
      },
      syncMoodleCourse: (id, {fileUrl, fetchMissing = false}) async {
        calls.add('moodle $id ${fileUrl ?? '*'} $fetchMissing');
        await onScan?.call();
        return moodleResult;
      },
      syncCloud: () async {
        calls.add('cloud');
        return cloudOk;
      },
      retry: LectureRetry(db),
      prioritize: prioritized.add,
    );
  });

  tearDown(() async {
    await db.close();
    dir.deleteSync(recursive: true);
  });

  Future<void> course(String id, String source, {String? folder}) => db
      .into(db.courses)
      .insert(
        CoursesCompanion.insert(
          id: id,
          name: id,
          source: source,
          folderPath: Value(folder),
        ),
      );

  Future<void> lecture(
    String id,
    String courseId, {
    String origin = 'folder',
    String status = 'ready',
    String sha = 'v1',
    String? path,
    String? url,
  }) async {
    await db
        .into(db.sourceFiles)
        .insert(
          SourceFilesCompanion.insert(
            id: 'sf-$id',
            courseId: courseId,
            lectureId: Value(id),
            origin: origin,
            fileName: '$id.pdf',
            mimeType: 'application/pdf',
            sizeBytes: 1,
            sha256: sha,
            localPath: Value(path),
            moodleFileUrl: Value(url),
            fileModifiedAt: DateTime.utc(2026),
          ),
        );
    await db
        .into(db.lectures)
        .insert(
          LecturesCompanion.insert(
            id: id,
            courseId: courseId,
            sourceFileId: 'sf-$id',
            title: id,
            outputLanguage: 'en',
            status: Value(status),
          ),
        );
  }

  Future<void> changeFile(String lectureId) async {
    await (db.update(db.sourceFiles)
          ..where((f) => f.id.equals('sf-$lectureId')))
        .write(const SourceFilesCompanion(sha256: Value('v2')));
    await (db.update(db.lectures)..where((l) => l.id.equals(lectureId))).write(
      const LecturesCompanion(status: Value('pending')),
    );
  }

  group('resyncCourse', () {
    Future<void> source(
      String id,
      String courseId,
      String kind, {
      bool removed = false,
    }) => db
        .into(db.courseSources)
        .insert(
          CourseSourcesCompanion.insert(
            id: id,
            courseId: courseId,
            kind: kind,
            name: id,
            deletedAt: Value(removed ? DateTime.utc(2026, 12, 6) : null),
          ),
        );

    test('a merged course resyncs every source: its folder and its Moodle course (#140)', () async {
      await course('c1', 'folder', folder: dir.path);
      await source('s-folder', 'c1', 'folder');
      await source('s-moodle', 'c1', 'moodle');
      final r = await resync.resyncCourse('c1');
      expect(r.problem, isNull);
      expect(calls, containsAllInOrder(['scan c1', 'moodle c1 * true']));
    });

    test(
      'a removed Moodle source is not fetched, and is not a problem (#140)',
      () async {
        await course('c1', 'moodle');
        await source('s-moodle', 'c1', 'moodle', removed: true);
        final r = await resync.resyncCourse('c1');
        expect(r.problem, isNull);
        expect(calls.where((c) => c.startsWith('moodle')), isEmpty);
      },
    );

    test('a folder problem still lets the Moodle source run', () async {
      await course('c1', 'folder');
      await source('s-folder', 'c1', 'folder');
      await source('s-moodle', 'c1', 'moodle');
      final r = await resync.resyncCourse('c1');
      expect(r.problem, ResyncProblem.notOnThisDevice);
      expect(calls, contains('moodle c1 * true'));
    });

    test('a folder course is rescanned, counted and synced', () async {
      await course('c1', 'folder', folder: dir.path);
      await lecture('a', 'c1');
      onScan = () async {
        await changeFile('a');
        await lecture('b', 'c1', status: 'pending');
      };
      final r = await resync.resyncCourse('c1');
      expect(calls, ['scan c1', 'cloud']);
      expect(r.newLectures, 1);
      expect(r.updatedLectures, 1);
      expect(r.problem, isNull);
      expect(r.upToDate, isFalse);
    });

    test('nothing new: up to date', () async {
      await course('c1', 'folder', folder: dir.path);
      await lecture('a', 'c1');
      final r = await resync.resyncCourse('c1');
      expect(r.upToDate, isTrue);
    });

    test('a Moodle course fetches only itself', () async {
      await course('m1', 'moodle');
      final r = await resync.resyncCourse('m1');
      // Missing local copies are fetched too (#266).
      expect(calls, ['moodle m1 * true', 'cloud']);
      expect(r.problem, isNull);
    });

    test('folder problems still sync with the cloud', () async {
      await course('elsewhere', 'folder');
      await course('gone', 'folder', folder: '${dir.path}/missing');
      expect(
        (await resync.resyncCourse('elsewhere')).problem,
        ResyncProblem.notOnThisDevice,
      );
      expect(
        (await resync.resyncCourse('gone')).problem,
        ResyncProblem.fileMissing,
      );
      expect(calls, ['cloud', 'cloud']);
    });

    test('Moodle errors become problems', () async {
      await course('m1', 'moodle');
      Future<ResyncProblem?> withResult(MoodleSyncResult r) async {
        moodleResult = r;
        return (await resync.resyncCourse('m1')).problem;
      }

      expect(
        await withResult(const MoodleSyncResult()),
        ResyncProblem.moodleNotConnected,
      );
      expect(
        await withResult(
          const MoodleSyncResult(
            courses: 1,
            error: MoodleErrorCode.invalidLogin,
          ),
        ),
        ResyncProblem.moodleSignIn,
      );
      expect(
        await withResult(
          const MoodleSyncResult(courses: 1, error: MoodleErrorCode.network),
        ),
        ResyncProblem.moodleOffline,
      );
      expect(
        await withResult(
          const MoodleSyncResult(courses: 1, error: MoodleErrorCode.unknown),
        ),
        ResyncProblem.moodleFailed,
      );
    });

    test('a failed cloud sync is reported; an earlier problem wins', () async {
      cloudOk = false;
      await course('c1', 'folder', folder: dir.path);
      await course('elsewhere', 'folder');
      expect(
        (await resync.resyncCourse('c1')).problem,
        ResyncProblem.cloudFailed,
      );
      expect(
        (await resync.resyncCourse('elsewhere')).problem,
        ResyncProblem.notOnThisDevice,
      );
    });

    test('an unknown or deleted course: notFound, nothing runs', () async {
      expect(
        (await resync.resyncCourse('nope')).problem,
        ResyncProblem.notFound,
      );
      expect(calls, isEmpty);
    });
  });

  group('resyncLecture', () {
    late String path;
    setUp(() async {
      path = '${dir.path}${Platform.pathSeparator}a.pdf';
      File(path).writeAsStringSync('x');
      await course('c1', 'folder', folder: dir.path);
    });

    test('a folder lecture re-reads its file; a change counts', () async {
      await lecture('a', 'c1', path: path);
      onScan = () => changeFile('a');
      final r = await resync.resyncLecture('a');
      expect(calls, ['file c1 a.pdf', 'cloud']);
      expect(r.updatedLectures, 1);
      expect(prioritized, ['a'], reason: 'changed, so pending: goes first');
    });

    test('a failed lecture is retried and goes first', () async {
      await lecture('a', 'c1', path: path, status: 'failed');
      final r = await resync.resyncLecture('a');
      expect(r.retried, isTrue);
      expect(r.upToDate, isFalse);
      final row = await (db.select(
        db.lectures,
      )..where((l) => l.id.equals('a'))).getSingle();
      expect(row.status, 'pending');
      expect(prioritized, ['a']);
    });

    test('a ready, unchanged lecture: up to date, not queued', () async {
      await lecture('a', 'c1', path: path);
      final r = await resync.resyncLecture('a');
      expect(r.upToDate, isTrue);
      expect(prioritized, isEmpty);
    });

    test(
      'a Moodle lecture fetches just its file, downloading a missing copy',
      () async {
        await course('m1', 'moodle');
        await lecture(
          'm',
          'm1',
          origin: 'moodle',
          url: 'https://moodle/f/1.pdf',
        );
        await resync.resyncLecture('m');
        expect(calls, ['moodle m1 https://moodle/f/1.pdf true', 'cloud']);
      },
    );

    test('file not on this device, or deleted', () async {
      await lecture('remote', 'c1');
      await lecture('gone', 'c1', path: '${dir.path}/gone.pdf');
      expect(
        (await resync.resyncLecture('remote')).problem,
        ResyncProblem.notOnThisDevice,
      );
      expect(
        (await resync.resyncLecture('gone')).problem,
        ResyncProblem.fileMissing,
      );
    });

    test('an unknown lecture: notFound', () async {
      expect(
        (await resync.resyncLecture('nope')).problem,
        ResyncProblem.notFound,
      );
    });
  });

  test(
    'with the real folder watcher: a new and a changed file are found',
    () async {
      final watcher = FolderWatcherService(
        db,
        settleDelay: const Duration(milliseconds: 20),
      );
      addTearDown(watcher.dispose);
      final folder = Directory('${dir.path}${Platform.pathSeparator}Algebra')
        ..createSync();
      File('${folder.path}${Platform.pathSeparator}Curs 1.pdf')
          .writeAsStringSync('one');
      await watcher.addFolder(folder.path);
      final courseId = (await db.select(db.courses).getSingle()).id;
      await watcher.scanFolder(courseId);
      final real = ResyncService(
        db: db,
        scanFolder: watcher.scanFolder,
        rescanFile: watcher.rescanFile,
        syncMoodleCourse: (id, {fileUrl, fetchMissing = false}) async =>
            const MoodleSyncResult(),
        syncCloud: () async => true,
        retry: LectureRetry(db),
        prioritize: prioritized.add,
      );

      expect((await real.resyncCourse(courseId)).upToDate, isTrue);

      File('${folder.path}${Platform.pathSeparator}Curs 2.pdf')
          .writeAsStringSync('two');
      final c1 = File('${folder.path}${Platform.pathSeparator}Curs 1.pdf')
        ..writeAsStringSync('one, edited');
      c1.setLastModifiedSync(DateTime.now().add(const Duration(minutes: 1)));
      final r = await real.resyncCourse(courseId);
      expect(r.newLectures, 1);
      expect(r.updatedLectures, 1);

      final curs1 = (await db.select(db.lectures).get()).singleWhere(
        (l) => l.title == 'Curs 1.pdf',
      );
      c1.writeAsStringSync('one, edited twice');
      c1.setLastModifiedSync(DateTime.now().add(const Duration(minutes: 2)));
      final one = await real.resyncLecture(curs1.id);
      expect(one.updatedLectures, 1);
      expect(prioritized, [curs1.id]);
    },
  );
}
