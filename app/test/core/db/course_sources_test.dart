import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/db/course_sources.dart';
import 'package:study_app/core/db/database.dart';

void main() {
  group('firstSourceId (#140)', () {
    // Same vectors as supabase/tests/database/contract_v6.test.sql (Python uuid.uuid5).
    test('matches the server for the test vectors', () {
      expect(
        firstSourceId('c0000000-0000-4000-8000-00000000000a'),
        '67334cdc-ba2e-5db1-9480-b94fdf32c63f',
      );
      expect(
        firstSourceId('3f2c1e5a-9b7d-4c8e-a1f0-123456789abc'),
        '44db342d-559c-5b3c-998a-bfc2bb46e635',
      );
    });

    test('ignores the case of the course id', () {
      expect(
        firstSourceId('3F2C1E5A-9B7D-4C8E-A1F0-123456789ABC'),
        firstSourceId('3f2c1e5a-9b7d-4c8e-a1f0-123456789abc'),
      );
    });

    test('RFC 4122 example (DNS namespace, python.org)', () {
      expect(
        uuidV5('6ba7b810-9dad-11d1-80b4-00c04fd430c8', 'python.org'),
        '886313e1-3b8a-5372-9b90-0c9aee199e5d',
      );
    });
  });

  group('ensureFirstSources', () {
    late AppDatabase db;

    setUp(() => db = AppDatabase(NativeDatabase.memory()));
    tearDown(() => db.close());

    Future<void> course(
      String id,
      String source, {
      String name = 'Databases',
      String? folderPath,
      String? site,
      int? moodleId,
      DateTime? deletedAt,
    }) => db
        .into(db.courses)
        .insert(
          CoursesCompanion.insert(
            id: id,
            name: name,
            source: source,
            folderPath: Value(folderPath),
            moodleSiteUrl: Value(site),
            moodleCourseId: Value(moodleId),
            deletedAt: Value(deletedAt),
          ),
        );

    Future<List<CourseSourceRow>> sources() =>
        db.select(db.courseSources).get();

    test(
      'a folder course gets one dirty source with the fixed id and its folder',
      () async {
        await course('c1', 'folder', folderPath: r'C:\Teams\DB');
        await CourseSourcesRepository.ensureFirstSources(db);

        final s = (await sources()).single;
        expect(s.id, firstSourceId('c1'));
        expect(s.courseId, 'c1');
        expect(s.kind, 'folder');
        expect(s.name, 'Folder: Databases');
        expect(s.folderPath, r'C:\Teams\DB');
        expect(s.moodleSiteUrl, isNull);
        expect(s.dirty, isTrue);
      },
    );

    test('a Moodle course gets a Moodle source', () async {
      await course(
        'c2',
        'moodle',
        name: 'OOP',
        site: 'https://moodle.x',
        moodleId: 7,
      );
      await CourseSourcesRepository.ensureFirstSources(db);

      final s = (await sources()).single;
      expect(s.kind, 'moodle');
      expect(s.name, 'Moodle: OOP');
      expect(s.moodleSiteUrl, 'https://moodle.x');
      expect(s.moodleCourseId, 7);
      expect(s.folderPath, isNull);
    });

    test('manual, deleted and incomplete Moodle courses get none', () async {
      await course('c1', 'manual');
      await course('c2', 'folder', deletedAt: DateTime.utc(2026, 12, 1));
      await course('c3', 'moodle', site: 'https://moodle.x');
      await CourseSourcesRepository.ensureFirstSources(db);
      expect(await sources(), isEmpty);
    });

    test('running it again changes nothing', () async {
      await course('c1', 'folder', folderPath: r'C:\Teams\DB');
      await CourseSourcesRepository.ensureFirstSources(db);
      await (db.update(db.courseSources))
          .write(const CourseSourcesCompanion(dirty: Value(false)));
      await CourseSourcesRepository.ensureFirstSources(db);

      final s = (await sources()).single;
      expect(s.dirty, isFalse, reason: 'no second write');
    });

    test('a source pulled from the server gets this device\'s folder, without a push', () async {
      await course('c1', 'folder', folderPath: r'D:\OneDrive\DB');
      await db
          .into(db.courseSources)
          .insert(
            CourseSourcesCompanion.insert(
              id: firstSourceId('c1'),
              courseId: 'c1',
              kind: 'folder',
              name: 'Teams: Databases',
            ),
          );
      await CourseSourcesRepository.ensureFirstSources(db);

      final s = (await sources()).single;
      expect(s.name, 'Teams: Databases', reason: 'the server row is kept');
      expect(s.folderPath, r'D:\OneDrive\DB');
      expect(s.dirty, isFalse, reason: 'folder_path is local only');
    });

    test('a removed first source is not recreated', () async {
      await course('c1', 'folder');
      await db
          .into(db.courseSources)
          .insert(
            CourseSourcesCompanion.insert(
              id: firstSourceId('c1'),
              courseId: 'c1',
              kind: 'folder',
              name: 'Folder: Databases',
              deletedAt: Value(DateTime.utc(2026, 12, 2)),
            ),
          );
      await CourseSourcesRepository.ensureFirstSources(db);
      expect((await sources()).single.deletedAt, isNotNull);
    });

    test(
      'a Moodle course already a source of another course is skipped',
      () async {
        await course('c1', 'moodle', site: 'https://moodle.x', moodleId: 7);
        await db
            .into(db.courseSources)
            .insert(
              CourseSourcesCompanion.insert(
                id: 'other',
                courseId: 'c9',
                kind: 'moodle',
                name: 'Moodle: OOP',
                moodleSiteUrl: const Value('https://moodle.x'),
                moodleCourseId: const Value(7),
              ),
            );
        await CourseSourcesRepository.ensureFirstSources(db);
        expect((await sources()).map((s) => s.id), ['other']);
      },
    );
  });

  group('linkFiles', () {
    late AppDatabase db;
    final t = DateTime.utc(2026, 12, 6);

    setUp(() => db = AppDatabase(NativeDatabase.memory()));
    tearDown(() => db.close());

    Future<void> source(
      String id,
      String courseId,
      String kind, {
      bool onServer = true,
    }) => db
        .into(db.courseSources)
        .insert(
          CourseSourcesCompanion.insert(
            id: id,
            courseId: courseId,
            kind: kind,
            name: id,
            serverUpdatedAt: Value(onServer ? t : null),
          ),
        );

    Future<void> file(
      String id,
      String courseId,
      String origin, {
      String? sourceId,
      DateTime? deletedAt,
    }) => db
        .into(db.sourceFiles)
        .insert(
          SourceFilesCompanion.insert(
            id: id,
            courseId: courseId,
            courseSourceId: Value(sourceId),
            origin: origin,
            fileName: '$id.pdf',
            mimeType: 'application/pdf',
            sizeBytes: 1,
            sha256: id,
            fileModifiedAt: t,
            deletedAt: Value(deletedAt),
          ),
        );

    Future<Map<String, String?>> links() async => {
      for (final f in await db.select(db.sourceFiles).get())
        f.id: f.courseSourceId,
    };

    test(
      'files get the only source of their origin, and are marked to push',
      () async {
        await source('s-folder', 'c1', 'folder');
        await source('s-moodle', 'c1', 'moodle');
        await file('f1', 'c1', 'folder');
        await file('f2', 'c1', 'moodle');
        await file('f3', 'c1', 'upload');
        await file('f4', 'c1', 'folder', sourceId: 'other');
        await CourseSourcesRepository.linkFiles(db, now: t);

        expect(await links(), {
          'f1': 's-folder',
          'f2': 's-moodle',
          'f3': null,
          'f4': 'other',
        });
        final f1 = await (db.select(
          db.sourceFiles,
        )..where((f) => f.id.equals('f1'))).getSingle();
        expect(f1.dirty, isTrue);
        expect(f1.updatedAt, t);
      },
    );

    test('not while the source is only on this device (server may lack the column)', () async {
      await source('s1', 'c1', 'folder', onServer: false);
      await file('f1', 'c1', 'folder');
      await CourseSourcesRepository.linkFiles(db, now: t);
      expect((await links())['f1'], isNull);
    });

    test(
      'two folder sources: which one is unknown, so files stay unlinked',
      () async {
        await source('s1', 'c1', 'folder');
        await source('s2', 'c1', 'folder');
        await file('f1', 'c1', 'folder');
        await CourseSourcesRepository.linkFiles(db, now: t);
        expect((await links())['f1'], isNull);
      },
    );

    test('deleted files and other courses are left alone', () async {
      await source('s1', 'c1', 'folder');
      await file('f1', 'c1', 'folder', deletedAt: t);
      await file('f2', 'c2', 'folder');
      await CourseSourcesRepository.linkFiles(db, now: t);
      expect(await links(), {'f1': null, 'f2': null});
    });
  });
}
