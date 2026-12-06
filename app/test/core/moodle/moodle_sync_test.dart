import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/core/moodle/moodle_account.dart';
import 'package:study_app/core/moodle/moodle_client.dart';
import 'package:study_app/core/moodle/moodle_sync.dart';
import 'package:study_app/features/sources/data/moodle_auth.dart';

import 'fake_linker.dart';
import 'fake_moodle.dart';

void main() {
  late FakeMoodle moodle;
  late AppDatabase db;
  late Directory dir;
  late MoodleAccountService accounts;
  late MoodleSyncService sync;

  setUp(() async {
    moodle = await FakeMoodle.start();
    db = AppDatabase(NativeDatabase.memory());
    dir = Directory.systemTemp.createTempSync('moodle_sync');
    accounts = MoodleAccountService(store: InMemoryMoodleTokenStore());
    sync = MoodleSyncService(
      db,
      accounts,
      downloadDirectory: () async => dir,
      random: Random(5),
    );
    moodle.contents[2] = [
      {
        'section': 0,
        'modules': [moodle.resource(10, 'Syllabus.pdf')],
      },
      {
        'section': 1,
        'modules': [
          moodle.resource(11, 'Lecture 1.pdf'),
          moodle.resource(12, 'Lecture 1 recording.mp3', mime: 'audio/mpeg'),
          moodle.resource(13, 'Exercises.docx'),
        ],
      },
    ];
  });

  tearDown(() async {
    await accounts.dispose();
    await moodle.close();
    await db.close();
    dir.deleteSync(recursive: true);
  });

  Future<void> signIn() =>
      accounts.signInWithToken(siteUrl: moodle.url, token: moodle.token);

  Future<List<LectureRow>> lectures() =>
      (db.select(db.lectures)
            ..where((l) => l.deletedAt.isNull())
            ..orderBy([(l) => OrderingTerm(expression: l.orderIndex)]))
          .get();

  test('a Moodle account linked to another Sparq account is not synced (#338)', () async {
    final linker = FakeLinker();
    final store = InMemoryMoodleTokenStore();
    // Connected before v12, so the token is on this device but not linked yet.
    final before = MoodleAccountService(store: store);
    await before.signInWithToken(siteUrl: moodle.url, token: moodle.token);
    await before.dispose();
    final taken = MoodleAccountService(store: store, linker: linker);
    addTearDown(taken.dispose);
    linker.failWith = const MoodleException(MoodleErrorCode.accountTaken);
    final paused = MoodleSyncService(
      db,
      taken,
      downloadDirectory: () async => dir,
      random: Random(5),
    );
    moodle.requests.clear();

    final r = await paused.syncOnce();
    expect(r.error, MoodleErrorCode.accountTaken);
    expect(r.courses, 0);
    expect(await lectures(), isEmpty);
    expect(
      moodle.requests,
      hasLength(1),
      reason: 'only the site info check: no course list, no downloads',
    );
    expect(moodle.downloads, isEmpty);
  });

  test('signed out: nothing happens', () async {
    final r = await sync.syncOnce();
    expect(r.courses, 0);
    expect(moodle.requests, isEmpty);
  });

  test(
    'Moodle courses become courses, lecture files become pending lectures',
    () async {
      await signIn();
      final r = await sync.syncOnce();
      expect(r.error, isNull);
      expect(r.courses, 1);
      expect(r.newLectures, 3);

      final course = await db.select(db.courses).getSingle();
      expect(course.name, 'Algorithms & Data');
      expect(course.code, 'ALG');
      expect(course.source, 'moodle');
      expect(course.moodleSiteUrl, moodle.url);
      expect(course.moodleCourseId, 2);
      expect(course.dirty, isTrue);

      final ls = await lectures();
      expect(ls.map((l) => l.title), [
        'Syllabus.pdf',
        'Lecture 1.pdf',
        'Lecture 1 recording.mp3',
      ]);
      expect(
        ls.every(
          (l) => l.status == 'pending' && l.dirty && l.courseId == course.id,
        ),
        isTrue,
      );

      final files = await db.select(db.sourceFiles).get();
      final lecture1 = files.singleWhere((f) => f.fileName == 'Lecture 1.pdf');
      expect(lecture1.origin, 'moodle');
      expect(
        lecture1.moodleFileUrl,
        contains('/webservice/pluginfile.php/11/'),
      );
      expect(lecture1.moodleFileUrl, isNot(contains(moodle.token)));
      expect(lecture1.mimeType, 'application/pdf');
      expect(lecture1.sha256, sha256Hex('content of Lecture 1.pdf'));
      expect(
        File(lecture1.localPath!).readAsStringSync(),
        'content of Lecture 1.pdf',
      );
      expect(lecture1.localPath, startsWith(dir.path));
      expect(
        files.singleWhere((f) => f.fileName.endsWith('.mp3')).mimeType,
        'audio/mpeg',
      );
    },
  );

  group('syncCourse: one course or one file (#143)', () {
    Future<String> appCourse(int moodleId) async => (await (db.select(
      db.courses,
    )..where((c) => c.moodleCourseId.equals(moodleId))).getSingle()).id;

    Future<SourceFileRow> fileNamed(String name) async =>
        (await db.select(db.sourceFiles).get()).singleWhere(
          (f) => f.fileName == name,
        );

    setUp(() {
      moodle.courses = [
        ...moodle.courses,
        {'id': 3, 'shortname': 'LA', 'fullname': 'Linear Algebra'},
      ];
      moodle.contents[3] = [
        {
          'section': 1,
          'modules': [moodle.resource(30, 'Curs 1.pdf')],
        },
      ];
    });

    test('only that course is fetched', () async {
      await signIn();
      await sync.syncOnce();
      (moodle.contents[2]![1]['modules']! as List).add(
        moodle.resource(14, 'Lecture 2.pptx'),
      );
      (moodle.contents[3]![0]['modules']! as List).add(
        moodle.resource(31, 'Curs 2.pdf'),
      );
      final r = await sync.syncCourse(await appCourse(3));
      expect(r.courses, 1);
      expect(r.newLectures, 1);
      expect(r.error, isNull);
      final titles = (await lectures()).map((l) => l.title);
      expect(titles, contains('Curs 2.pdf'));
      expect(titles, isNot(contains('Lecture 2.pptx')));
    });

    test(
      'with fileUrl only that file; fetchMissing downloads a missing copy',
      () async {
        await signIn();
        await sync.syncOnce();
        final course = await appCourse(2);
        final lecture1 = await fileNamed('Lecture 1.pdf');
        File(lecture1.localPath!).deleteSync();
        moodle.downloads.clear();

        // Same time on Moodle: without fetchMissing nothing is downloaded.
        await sync.syncCourse(course, fileUrl: lecture1.moodleFileUrl);
        expect(moodle.downloads, isEmpty);

        final r = await sync.syncCourse(
          course,
          fileUrl: lecture1.moodleFileUrl,
          fetchMissing: true,
        );
        expect(r.error, isNull);
        expect(moodle.downloads, hasLength(1));
        expect(
          File((await fileNamed('Lecture 1.pdf')).localPath!).existsSync(),
          isTrue,
        );
        expect(await lectures(), hasLength(4), reason: 'no new lecture');
      },
    );

    test('the regular sync fetches missing files only in chosen courses, '
        'and only those still waiting with no cloud copy (#266)', () async {
      final chosen = <String>{};
      final auto = MoodleSyncService(
        db,
        accounts,
        downloadDirectory: () async => dir,
        random: Random(6),
        isChosen: (id) async => chosen.contains(id),
      );
      await signIn();
      await auto.syncOnce();
      final course = await appCourse(2);

      // As on a new device: the rows came through sync, the files are not here.
      Future<void> notHere(
        String name, {
        String? status,
        bool cloud = false,
      }) async {
        final f = await fileNamed(name);
        File(f.localPath!).deleteSync();
        if (cloud) {
          await (db.update(
            db.sourceFiles,
          )..where((x) => x.id.equals(f.id))).write(
            SourceFilesCompanion(
              storagePath: Value('u/${f.sha256}'),
              storedAt: Value(DateTime.utc(2026, 12, 5)),
            ),
          );
        }
        if (status != null) {
          await (db.update(db.lectures)
                ..where((l) => l.sourceFileId.equals(f.id)))
              .write(LecturesCompanion(status: Value(status)));
        }
      }

      await notHere('Syllabus.pdf', status: 'ready'); // processed already
      await notHere('Lecture 1.pdf'); // waiting, nowhere to process from
      await notHere(
        'Lecture 1 recording.mp3',
        cloud: true,
      ); // the cloud copy will do
      moodle.downloads.clear();

      await auto.syncOnce();
      expect(moodle.downloads, isEmpty, reason: 'course not chosen');

      chosen.add(course);
      final r = await auto.syncOnce();
      expect(r.error, isNull);
      expect(moodle.downloads, hasLength(1));
      expect(
        File((await fileNamed('Lecture 1.pdf')).localPath!).existsSync(),
        isTrue,
      );
      expect(await lectures(), hasLength(4), reason: 'no new lecture');

      moodle.downloads.clear();
      await auto.syncOnce();
      expect(moodle.downloads, isEmpty, reason: 'it is here now');
    });

    test('signed out, or not a Moodle course: courses 0', () async {
      expect((await sync.syncCourse('nope')).courses, 0);
      await signIn();
      await sync.syncOnce();
      expect((await sync.syncCourse('nope')).courses, 0);
    });

    test('a course resync during a full sync does not import twice', () async {
      await signIn();
      await sync.syncOnce();
      (moodle.contents[3]![0]['modules']! as List).add(
        moodle.resource(31, 'Curs 2.pdf'),
      );
      final course = await appCourse(3);
      await Future.wait([sync.syncOnce(), sync.syncCourse(course)]);
      expect(
        (await lectures()).where((l) => l.title == 'Curs 2.pdf'),
        hasLength(1),
      );
    });
  });

  test('a second sync downloads nothing and creates nothing', () async {
    await signIn();
    await sync.syncOnce();
    moodle.downloads.clear();
    final r = await sync.syncOnce();
    expect(r.newLectures, 0);
    expect(moodle.downloads, isEmpty);
    expect(await db.select(db.courses).get(), hasLength(1));
    expect(await lectures(), hasLength(3));
  });

  test('a new file on Moodle is added after the existing ones', () async {
    await signIn();
    await sync.syncOnce();
    (moodle.contents[2]![1]['modules']! as List).add(
      moodle.resource(14, 'Lecture 2.pptx'),
    );
    moodle.downloads.clear();
    final r = await sync.syncOnce();
    expect(r.newLectures, 1);
    expect(moodle.downloads, hasLength(1));
    expect((await lectures()).last.title, 'Lecture 2.pptx');
    expect((await lectures()).last.orderIndex, 3);
  });

  test('a file changed on Moodle is downloaded again and reprocessed', () async {
    await signIn();
    await sync.syncOnce();
    await db
        .update(db.lectures)
        .write(
          const LecturesCompanion(status: Value('ready'), dirty: Value(false)),
        );
    final modules = moodle.contents[2]![1]['modules']! as List;
    moodle.files['/webservice/pluginfile.php/11/mod_resource/content/1/Lecture 1.pdf'] =
        utf8.encode('v2');
    modules[0] = moodle.resource(11, 'Lecture 1.pdf', timeModified: 1800000000);

    final r = await sync.syncOnce();
    expect(r.updated, 1);
    final l = (await lectures()).singleWhere((l) => l.title == 'Lecture 1.pdf');
    expect(l.status, 'pending');
    final f = (await db.select(db.sourceFiles).get()).singleWhere(
      (f) => f.fileName == 'Lecture 1.pdf',
    );
    expect(f.sizeBytes, 2);
    expect(
      f.fileModifiedAt,
      DateTime.fromMillisecondsSinceEpoch(1800000000 * 1000, isUtc: true),
    );
    expect((await lectures()).where((l) => l.status == 'ready'), hasLength(2));
  });

  test('a re-uploaded file with a new time but the same content is not reprocessed', () async {
    await signIn();
    await sync.syncOnce();
    await db
        .update(db.lectures)
        .write(const LecturesCompanion(status: Value('ready')));
    final modules = moodle.contents[2]![1]['modules']! as List;
    modules[0] = moodle.resource(11, 'Lecture 1.pdf', timeModified: 1800000000);
    final r = await sync.syncOnce();
    expect(r.updated, 0);
    expect((await lectures()).every((l) => l.status == 'ready'), isTrue);
  });

  test(
    'a Moodle course merged into a folder course is found by its source (#140)',
    () async {
      // After merge_courses the Moodle course is a source of a course made from a Teams folder.
      await db
          .into(db.courses)
          .insert(
            CoursesCompanion.insert(
              id: 'teams',
              name: 'Algorithms (Teams)',
              source: 'folder',
            ),
          );
      await db
          .into(db.courseSources)
          .insert(
            CourseSourcesCompanion.insert(
              id: 'src-moodle',
              courseId: 'teams',
              kind: 'moodle',
              name: 'Moodle: ALG',
              moodleSiteUrl: Value(moodle.url),
              moodleCourseId: const Value(2),
            ),
          );
      await signIn();
      final r = await sync.syncOnce();

      expect(r.newLectures, 3);
      final courses = await db.select(db.courses).get();
      expect(courses.map((c) => c.id), ['teams'], reason: 'no second course');
      expect((await lectures()).every((l) => l.courseId == 'teams'), isTrue);
    },
  );

  test(
    'a Moodle course removed from its course is not imported again (#140)',
    () async {
      await db
          .into(db.courses)
          .insert(
            CoursesCompanion.insert(
              id: 'teams',
              name: 'Algorithms',
              source: 'folder',
            ),
          );
      await db
          .into(db.courseSources)
          .insert(
            CourseSourcesCompanion.insert(
              id: 'src-moodle',
              courseId: 'teams',
              kind: 'moodle',
              name: 'Moodle: ALG',
              moodleSiteUrl: Value(moodle.url),
              moodleCourseId: const Value(2),
              deletedAt: Value(DateTime.utc(2026, 12, 6)),
            ),
          );
      await signIn();
      final r = await sync.syncOnce();

      expect(r.error, isNull);
      expect(r.courses, 0);
      expect(r.newLectures, 0);
      expect((await db.select(db.courses).get()).map((c) => c.id), ['teams']);
    },
  );

  test('syncing one course uses its Moodle source; a removed one fetches nothing (#140)', () async {
    await db
        .into(db.courses)
        .insert(
          CoursesCompanion.insert(
            id: 'teams',
            name: 'Algorithms',
            source: 'folder',
          ),
        );
    await db
        .into(db.courseSources)
        .insert(
          CourseSourcesCompanion.insert(
            id: 'src-moodle',
            courseId: 'teams',
            kind: 'moodle',
            name: 'Moodle: ALG',
            moodleSiteUrl: Value(moodle.url),
            moodleCourseId: const Value(2),
          ),
        );
    await signIn();
    final r = await sync.syncCourse('teams');
    expect(r.courses, 1);
    expect(r.newLectures, 3);

    await (db.update(db.courseSources)).write(
      CourseSourcesCompanion(deletedAt: Value(DateTime.utc(2026, 12, 6))),
    );
    moodle.downloads.clear();
    final again = await sync.syncCourse('teams', fetchMissing: true);
    expect(again.courses, 0);
    expect(moodle.downloads, isEmpty);
  });

  test('the same file twice on Moodle is one lecture', () async {
    final modules = moodle.contents[2]![1]['modules']! as List;
    moodle.files['/webservice/pluginfile.php/15/mod_resource/content/1/Copy.pdf'] =
        utf8.encode('content of Lecture 1.pdf');
    modules.add(moodle.resource(15, 'Copy.pdf'));
    await signIn();
    final r = await sync.syncOnce();
    expect(r.newLectures, 3);
    expect(
      dir.listSync(recursive: true).whereType<File>().map((f) => f.path),
      isNot(anyElement(endsWith('Copy.pdf'))),
    );
    // Recorded on the existing lecture (#140)...
    final copy = await (db.select(
      db.sourceFiles,
    )..where((s) => s.fileName.equals('Copy.pdf'))).getSingle();
    final original =
        await (db.select(db.sourceFiles)..where(
              (s) => s.sha256.equals(copy.sha256) & s.id.equals(copy.id).not(),
            ))
            .getSingle();
    expect(copy.lectureId, original.lectureId);
    expect(copy.localPath, isNull);
    // ...so the next sync does not download it again.
    final before = moodle.downloads.length;
    await sync.syncOnce();
    expect(moodle.downloads.length, before);
  });

  test(
    'a renamed course keeps its user name; courses are matched by Moodle id',
    () async {
      await signIn();
      await sync.syncOnce();
      await db
          .update(db.courses)
          .write(const CoursesCompanion(name: Value('My Algo')));
      moodle.courses = [
        {'id': 2, 'shortname': 'ALG', 'fullname': 'Renamed on Moodle'},
        {'id': 3, 'shortname': 'BIO', 'fullname': 'Biology'},
      ];
      final r = await sync.syncOnce();
      expect(r.courses, 2);
      final names = (await db.select(db.courses).get()).map((c) => c.name);
      expect(names, unorderedEquals(['My Algo', 'Biology']));
    },
  );

  test(
    'a file that cannot be downloaded is skipped; the rest still syncs',
    () async {
      moodle.files.remove(
        '/webservice/pluginfile.php/10/mod_resource/content/1/Syllabus.pdf',
      );
      await signIn();
      final r = await sync.syncOnce();
      expect(r.error, isNull);
      expect((await lectures()).map((l) => l.title), [
        'Lecture 1.pdf',
        'Lecture 1 recording.mp3',
      ]);
    },
  );

  test('a revoked token stops the sync with invalidLogin', () async {
    await signIn();
    moodle.token = 'rotated-token-000000000';
    final r = await sync.syncOnce();
    expect(r.error, MoodleErrorCode.invalidLogin);
    expect(await db.select(db.courses).get(), isEmpty);
  });

  test('offline: stops with network, keeps what was synced', () async {
    await signIn();
    await sync.syncOnce();
    await moodle.close();
    final r = await sync.syncOnce();
    expect(r.error, MoodleErrorCode.network);
    expect(await lectures(), hasLength(3));
  });

  test('concurrent syncs share one run', () async {
    await signIn();
    final results = await Future.wait([sync.syncOnce(), sync.syncOnce()]);
    expect(results[0], same(results[1]));
    expect(await lectures(), hasLength(3));
  });

  test('the controller syncs on sign-in', () async {
    final controller = MoodleSyncController(
      sync,
      accounts,
      interval: const Duration(hours: 1),
    );
    addTearDown(controller.dispose);
    controller.start();
    final next = controller.results.firstWhere((r) => r.courses > 0);
    await signIn();
    expect((await next).newLectures, 3);
  });

  test('unsafe file names are stored safely', () async {
    moodle.contents[2] = [
      {
        'section': 1,
        'modules': [moodle.resource(20, 'What? A: lecture.pdf')],
      },
    ];
    await signIn();
    await sync.syncOnce();
    final f = await db.select(db.sourceFiles).getSingle();
    expect(f.fileName, 'What? A: lecture.pdf');
    expect(f.localPath, endsWith('20_What_ A_ lecture.pdf'));
    expect(File(f.localPath!).existsSync(), isTrue);
  });
}

String sha256Hex(String text) => sha256.convert(utf8.encode(text)).toString();
