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
            raw.execute('DROP TABLE study_plans');
            raw.execute(_v1StudyPlans);
            raw.execute(_v1Plan);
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
      expect(version.data.values.single, 2);
    },
  );
}
