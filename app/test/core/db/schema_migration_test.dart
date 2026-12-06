import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/db/database.dart';

/// The study_plans table as schema version 1 created it (before contract v4, #93).
const _v1StudyPlans = '''
CREATE TABLE "study_plans" (
  "created_at" TEXT NOT NULL, "updated_at" TEXT NOT NULL, "deleted_at" TEXT NULL,
  "server_updated_at" TEXT NULL, "dirty" INTEGER NOT NULL DEFAULT 0 CHECK ("dirty" IN (0, 1)),
  "id" TEXT NOT NULL, "course_id" TEXT NOT NULL, "exam_date" TEXT NOT NULL,
  "hours_per_day" TEXT NOT NULL, "start_date" TEXT NOT NULL,
  "fits" INTEGER NOT NULL CHECK ("fits" IN (0, 1)), "required_hours_per_day" REAL NOT NULL,
  "generated_at" TEXT NOT NULL, PRIMARY KEY ("id"))''';

const _v1Plan =
    "INSERT INTO study_plans VALUES ('2026-12-01T10:00:00.000Z', "
    "'2026-12-01T10:00:00.000Z', NULL, '2026-12-01T10:00:01.000Z', 0, 'p1', 'c1', "
    "'2027-01-20', '{\"mon\":2,\"tue\":2,\"wed\":2,\"thu\":2,\"fri\":2,\"sat\":0,\"sun\":0}', "
    "'2026-12-01', 1, 1.5, '2026-12-01T10:00:00.000Z')";

void main() {
  late Directory dir;
  late File file;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('schema');
    file = File('${dir.path}${Platform.pathSeparator}app.sqlite');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test(
    'v1 -> v2 keeps plans as exam plans and allows plans without an exam date',
    () async {
      // Create every table with the current schema, then close.
      final fresh = AppDatabase(NativeDatabase(file));
      await fresh.customSelect('SELECT 1').get();
      await fresh.close();

      // Turn the file back into version 1 (old study_plans shape, one plan). `setup` runs on
      // the raw file before drift reads the schema version, so drift then upgrades from 1.
      var downgraded = false;
      final db = AppDatabase(
        NativeDatabase(
          file,
          setup: (raw) {
            if (downgraded) return;
            downgraded = true;
            _dropV6(raw);
            raw.execute('DROP TABLE study_plans');
            raw.execute(_v1StudyPlans);
            raw.execute(_v1Plan);
            _dropV7(raw);
            _dropV9(raw);
            raw.execute('PRAGMA user_version = 1');
          },
        ),
      );
      addTearDown(db.close);

      final plan = await db.select(db.studyPlans).getSingle();
      expect(plan.goal, 'exam');
      expect(plan.examDate, '2027-01-20');
      expect(plan.targetDate, isNull);
      expect(plan.serverUpdatedAt, isNotNull, reason: 'sync state survives');
      expect(plan.hoursPerDay, contains('"mon":2'));

      await db
          .into(db.studyPlans)
          .insert(
            StudyPlansCompanion.insert(
              id: 'p2',
              courseId: 'c2',
              goal: const Value('catch_up'),
              targetDate: const Value('2026-12-20'),
              hoursPerDay: '{}',
              startDate: '2026-12-06',
              fits: true,
              requiredHoursPerDay: 1,
              generatedAt: DateTime.utc(2026, 12, 6),
            ),
          );
      final catchUp = await (db.select(
        db.studyPlans,
      )..where((p) => p.id.equals('p2'))).getSingle();
      expect(catchUp.examDate, isNull);

      final version = await db.customSelect('PRAGMA user_version').getSingle();
      expect(version.data.values.single, 8);
    },
  );

  test(
    'v2 -> v3 adds the personalised plan columns and preferences (#174)',
    () async {
      final fresh = AppDatabase(NativeDatabase(file));
      await fresh
          .into(fresh.studyPlans)
          .insert(
            StudyPlansCompanion.insert(
              id: 'p1',
              courseId: 'c1',
              examDate: const Value('2027-01-20'),
              hoursPerDay: '{}',
              startDate: '2026-12-01',
              fits: true,
              requiredHoursPerDay: 1,
              generatedAt: DateTime.utc(2026, 12, 1),
            ),
          );
      await fresh
          .into(fresh.studyTasks)
          .insert(
            StudyTasksCompanion.insert(
              id: 't1',
              planId: 'p1',
              date: '2026-12-02',
              phase: 'learn',
              type: 'learn_lecture',
              estimatedMinutes: 40,
            ),
          );
      await fresh.close();

      var downgraded = false;
      final db = AppDatabase(
        NativeDatabase(
          file,
          setup: (raw) {
            if (downgraded) return;
            downgraded = true;
            _dropV10Plans(raw);
            _dropV6(raw);
            raw.execute('ALTER TABLE study_plans DROP COLUMN adjustments');
            raw.execute('ALTER TABLE study_plans DROP COLUMN advice_text');
            _dropV7(raw);
            _dropV9(raw);
            raw.execute('PRAGMA user_version = 2');
          },
        ),
      );
      addTearDown(db.close);

      final plan = await db.select(db.studyPlans).getSingle();
      expect(plan.adjustments, '[]');
      expect(plan.adviceText, isNull);
      final task = await db.select(db.studyTasks).getSingle();
      expect(task.actualMinutes, isNull);
      expect(task.estimatedMinutes, 40);

      await db
          .into(db.studyPreferences)
          .insert(StudyPreferencesCompanion.insert(id: 'sp1'));
      final prefs = await db.select(db.studyPreferences).getSingle();
      expect(prefs.sessionMinutes, 45);
      expect(prefs.restDays, '[]');
      expect(prefs.aiAdvice, isFalse);

      final version = await db.customSelect('PRAGMA user_version').getSingle();
      expect(version.data.values.single, 8);
    },
  );

  test(
    'v3 -> v4 adds the cloud storage columns to source files (#188)',
    () async {
      final fresh = AppDatabase(NativeDatabase(file));
      await fresh
          .into(fresh.sourceFiles)
          .insert(
            SourceFilesCompanion.insert(
              id: 'sf1',
              courseId: 'c1',
              origin: 'folder',
              fileName: 'Curs 1.pdf',
              mimeType: 'application/pdf',
              sizeBytes: 10,
              sha256: 'ab' * 32,
              localPath: const Value('C:/Teams/Curs 1.pdf'),
              fileModifiedAt: DateTime.utc(2026, 12, 1),
            ),
          );
      await fresh.close();

      var downgraded = false;
      final db = AppDatabase(
        NativeDatabase(
          file,
          setup: (raw) {
            if (downgraded) return;
            downgraded = true;
            _dropV10Plans(raw);
            _dropV10Prefs(raw);
            _dropV6(raw);
            _dropV9(raw);
            raw.execute('PRAGMA user_version = 3');
          },
        ),
      );
      addTearDown(db.close);

      final row = await db.select(db.sourceFiles).getSingle();
      expect(
        row.localPath,
        'C:/Teams/Curs 1.pdf',
        reason: 'existing rows are kept',
      );
      expect(row.storagePath, isNull);
      expect(row.storedAt, isNull);
      final version = await db.customSelect('PRAGMA user_version').getSingle();
      expect(version.data.values.single, 8);
    },
  );

  test('v4 -> v5 adds course sources and duplicate lectures (#140)', () async {
    final fresh = AppDatabase(NativeDatabase(file));
    await fresh
        .into(fresh.courses)
        .insert(
          CoursesCompanion.insert(
            id: 'c1',
            name: 'Databases',
            source: 'folder',
          ),
        );
    await fresh.close();

    var downgraded = false;
    final db = AppDatabase(
      NativeDatabase(
        file,
        setup: (raw) {
          if (downgraded) return;
          downgraded = true;
          _dropV10Plans(raw);
          _dropV10Prefs(raw);
          _dropV6(raw);
          raw.execute('PRAGMA user_version = 4');
        },
      ),
    );
    addTearDown(db.close);

    expect((await db.select(db.courses).getSingle()).name, 'Databases');
    expect(await db.select(db.courseSources).get(), isEmpty);
    expect((await db.select(db.lectures).get()), isEmpty);
    final version = await db.customSelect('PRAGMA user_version').getSingle();
    expect(version.data.values.single, 8);
  });

  test('v5 -> v6 adds break dates and pinned lectures (#264)', () async {
    final fresh = AppDatabase(NativeDatabase(file));
    await fresh
        .into(fresh.studyPlans)
        .insert(
          StudyPlansCompanion.insert(
            id: 'p1',
            courseId: 'c1',
            hoursPerDay: '{}',
            startDate: '2026-12-07',
            fits: true,
            requiredHoursPerDay: 1,
            generatedAt: DateTime.utc(2026, 12, 7),
          ),
        );
    await fresh
        .into(fresh.studyPreferences)
        .insert(
          StudyPreferencesCompanion.insert(
            id: 'sp1',
            sessionMinutes: const Value(30),
          ),
        );
    await fresh.close();

    var downgraded = false;
    final db = AppDatabase(
      NativeDatabase(
        file,
        setup: (raw) {
          if (downgraded) return;
          downgraded = true;
          _dropV10Plans(raw);
          _dropV10Prefs(raw);
          raw.execute('PRAGMA user_version = 5');
        },
      ),
    );
    addTearDown(db.close);

    expect((await db.select(db.studyPlans).getSingle()).pinnedLectureIds, '[]');
    final prefs = await db.select(db.studyPreferences).getSingle();
    expect(prefs.breakDates, '[]');
    expect(prefs.sessionMinutes, 30, reason: 'existing rows are kept');
    final version = await db.customSelect('PRAGMA user_version').getSingle();
    expect(version.data.values.single, 8);
  });

  test('v6 -> v7 adds concept links (#315)', () async {
    final fresh = AppDatabase(NativeDatabase(file));
    await fresh
        .into(fresh.courses)
        .insert(
          CoursesCompanion.insert(
            id: 'c1',
            name: 'Algorithms',
            source: 'folder',
          ),
        );
    await fresh.close();

    var downgraded = false;
    final db = AppDatabase(
      NativeDatabase(
        file,
        setup: (raw) {
          if (downgraded) return;
          downgraded = true;
          raw.execute('DROP TABLE concept_links');
          raw.execute('PRAGMA user_version = 6');
        },
      ),
    );
    addTearDown(db.close);

    await db
        .into(db.conceptLinks)
        .insert(
          ConceptLinksCompanion.insert(
            id: 'x1',
            courseId: 'c1',
            fromLectureId: 'l2',
            fromConceptId: 'k1',
            toLectureId: 'l1',
            toConceptId: 'k2',
            type: 'same_as',
          ),
        );
    expect((await db.select(db.conceptLinks).getSingle()).type, 'same_as');
    expect((await db.select(db.courses).getSingle()).name, 'Algorithms');
    final version = await db.customSelect('PRAGMA user_version').getSingle();
    expect(version.data.values.single, 8);
  });

  test('v7 -> v8 adds the linked Moodle account table (#338)', () async {
    final fresh = AppDatabase(NativeDatabase(file));
    await fresh
        .into(fresh.courses)
        .insert(
          CoursesCompanion.insert(id: 'c1', name: 'Algebra', source: 'manual'),
        );
    await fresh.close();

    var downgraded = false;
    final db = AppDatabase(
      NativeDatabase(
        file,
        setup: (raw) {
          if (downgraded) return;
          downgraded = true;
          raw.execute('DROP TABLE moodle_accounts');
          raw.execute('PRAGMA user_version = 7');
        },
      ),
    );
    addTearDown(db.close);

    expect(await db.select(db.moodleAccounts).get(), isEmpty);
    await db
        .into(db.moodleAccounts)
        .insert(
          MoodleAccountsCompanion.insert(
            id: 'm1',
            siteUrl: 'https://moodle.example.edu',
            moodleUserId: 42,
            username: 'alice',
            linkedAt: DateTime.utc(2026, 12, 6),
          ),
        );
    expect((await db.select(db.moodleAccounts).getSingle()).moodleUserId, 42);
    expect(
      (await db.select(db.courses).getSingle()).name,
      'Algebra',
      reason: 'existing rows are kept',
    );
    final version = await db.customSelect('PRAGMA user_version').getSingle();
    expect(version.data.values.single, 8);
  });
}

/// Removes what schema version 6 (contract v10) added to plans.
void _dropV10Plans(dynamic raw) {
  raw.execute('ALTER TABLE study_plans DROP COLUMN pinned_lecture_ids');
}

/// Removes what schema version 6 (contract v10) added to preferences.
void _dropV10Prefs(dynamic raw) {
  raw.execute('ALTER TABLE study_preferences DROP COLUMN break_dates');
}

/// Removes what schema version 5 (contract v6) added.
void _dropV6(dynamic raw) {
  raw.execute('DROP TABLE IF EXISTS course_sources');
  raw.execute('ALTER TABLE source_files DROP COLUMN course_source_id');
  raw.execute('ALTER TABLE lectures DROP COLUMN duplicate_of');
}

/// Removes what schema version 4 (contract v9) added to source files.
void _dropV9(dynamic raw) {
  raw.execute('ALTER TABLE source_files DROP COLUMN storage_path');
  raw.execute('ALTER TABLE source_files DROP COLUMN stored_at');
}

/// Removes what schema version 3 (contract v7) added to tasks and preferences.
void _dropV7(dynamic raw) {
  raw.execute('DROP TABLE study_preferences');
  raw.execute('ALTER TABLE study_tasks DROP COLUMN actual_minutes');
}
