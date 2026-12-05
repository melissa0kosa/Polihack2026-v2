import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/db/course_sources.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/core/watcher/source_remover.dart';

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

  group('remove from course', () {
    late AppDatabase db;
    final t = DateTime.utc(2026, 12, 6);

    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      for (final (id, kind) in [('teams', 'folder'), ('moodle', 'moodle')]) {
        await db
            .into(db.courseSources)
            .insert(
              CourseSourcesCompanion.insert(
                id: id,
                courseId: 'c1',
                kind: kind,
                name: id,
              ),
            );
      }
    });
    tearDown(() => db.close());

    Future<void> file(
      String id,
      String lecture,
      String origin, {
      String? source,
    }) async {
      await db
          .into(db.sourceFiles)
          .insert(
            SourceFilesCompanion.insert(
              id: id,
              courseId: 'c1',
              courseSourceId: Value(source),
              lectureId: Value(lecture),
              origin: origin,
              fileName: '$id.pdf',
              mimeType: 'application/pdf',
              sizeBytes: 1,
              sha256: id,
              fileModifiedAt: t,
            ),
          );
      await db
          .into(db.lectures)
          .insertOnConflictUpdate(
            LecturesCompanion.insert(
              id: lecture,
              courseId: 'c1',
              sourceFileId: id,
              title: lecture,
              outputLanguage: 'en',
            ),
          );
    }

    Future<void> cards(String lecture, int n) async {
      for (var i = 0; i < n; i++) {
        await db
            .into(db.flashcards)
            .insert(
              FlashcardsCompanion.insert(
                id: '$lecture-card$i',
                lectureId: lecture,
                courseId: 'c1',
                front: 'Q',
                back: 'A',
                bloomLevel: 'remember',
              ),
            );
      }
    }

    Future<Set<String>> live(TableInfo<Table, dynamic> table) async {
      final rows = await db
          .customSelect(
            'SELECT id FROM ${table.actualTableName} WHERE deleted_at IS NULL',
          )
          .get();
      return {for (final r in rows) r.read<String>('id')};
    }

    test('removes the source, its files and lectures left without files; counts cards', () async {
      await file('f1', 'l1', 'folder', source: 'teams');
      await file('f2', 'l2', 'folder'); // before v6: no course_source_id
      await file('f3', 'l3', 'folder', source: 'teams');
      await file('f3m', 'l3', 'moodle', source: 'moodle'); // l3 also on Moodle
      await file('f4', 'l4', 'moodle', source: 'moodle');
      await cards('l1', 2);
      await cards('l2', 1);
      await cards('l3', 5);

      final preview = await CourseSourcesRepository.previewRemove(db, 'teams');
      expect((preview.lectures, preview.cards), (2, 3));
      expect(await live(db.lectures), {
        'l1',
        'l2',
        'l3',
        'l4',
      }, reason: 'preview changes nothing');

      final removed = await CourseSourcesRepository.removeSource(
        db,
        'teams',
        now: t,
      );
      expect((removed.lectures, removed.cards), (2, 3));
      expect(await live(db.courseSources), {'moodle'});
      expect(await live(db.sourceFiles), {'f3m', 'f4'});
      expect(await live(db.lectures), {
        'l3',
        'l4',
      }, reason: 'l3 keeps its Moodle file');
      final dirty = await (db.select(
        db.lectures,
      )..where((l) => l.id.equals('l1'))).getSingle();
      expect((dirty.dirty, dirty.deletedAt, dirty.updatedAt), (true, t, t));
    });

    test(
      'with two sources of one kind, unlinked files are not guessed',
      () async {
        await db
            .into(db.courseSources)
            .insert(
              CourseSourcesCompanion.insert(
                id: 'teams2',
                courseId: 'c1',
                kind: 'folder',
                name: 'x',
              ),
            );
        await file('f1', 'l1', 'folder');
        await file('f2', 'l2', 'folder', source: 'teams');
        await CourseSourcesRepository.removeSource(db, 'teams', now: t);
        expect(await live(db.sourceFiles), {'f1'});
      },
    );

    test('a removed or unknown source removes nothing', () async {
      await file('f1', 'l1', 'folder', source: 'teams');
      await CourseSourcesRepository.removeSource(db, 'teams', now: t);
      final again = await CourseSourcesRepository.removeSource(
        db,
        'teams',
        now: t,
      );
      expect((again.lectures, again.cards), (0, 0));
      final none = await CourseSourcesRepository.previewRemove(db, 'nope');
      expect((none.lectures, none.cards), (0, 0));
    });

    test(
      'SourceRemover stops watching a folder first, not for Moodle',
      () async {
        final stopped = <String>[];
        final remover = SourceRemover(
          db,
          stopWatching: (id) async => stopped.add(id),
        );
        await file('f1', 'l1', 'folder', source: 'teams');
        await remover.remove('moodle');
        expect(stopped, isEmpty);
        await remover.remove('teams');
        expect(stopped, ['c1']);
        expect(await live(db.courseSources), isEmpty);
        await remover.unlinkOnThisDevice('c1');
        expect(stopped, ['c1', 'c1']);
      },
    );
  });
}
