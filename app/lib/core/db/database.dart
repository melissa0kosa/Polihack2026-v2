import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import 'tables.dart';

part 'database.g.dart';

/// The app's local SQLite database (issue #13). The app works from this database only; sync
/// (core/sync) moves rows between it and Supabase.
@DriftDatabase(
  tables: [
    Courses,
    CourseSources,
    SourceFiles,
    Lectures,
    Notes,
    Flashcards,
    CardStates,
    ReviewLogs,
    QuizQuestions,
    QuizAttempts,
    StudyPlans,
    StudyTasks,
    StudyPreferences,
    ConceptLinks,
    MoodleAccounts,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.executor);

  /// The database file in the app's support directory (on Windows under %APPDATA%). Not the
  /// default Documents folder, which is often synced by OneDrive: syncing an open SQLite file
  /// can corrupt it.
  factory AppDatabase.open() => AppDatabase(
    driftDatabase(
      name: 'study_app',
      native: const DriftNativeOptions(
        databaseDirectory: getApplicationSupportDirectory,
      ),
    ),
  );

  @override
  int get schemaVersion => 8;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
      for (final statement in [..._indexes, _courseSourcesIndex]) {
        await customStatement(statement);
      }
    },
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        // Contract v4 (#93): study plan goals. Rebuilds the table so exam_date can be null;
        // existing plans become `exam` plans.
        // The rebuild uses today's table shape, so it also adds the v7 and v10 plan columns.
        await m.alterTable(
          TableMigration(
            studyPlans,
            newColumns: [
              studyPlans.goal,
              studyPlans.targetDate,
              studyPlans.adjustments,
              studyPlans.adviceText,
              studyPlans.pinnedLectureIds,
            ],
          ),
        );
      } else if (from < 3) {
        await m.addColumn(studyPlans, studyPlans.adjustments);
        await m.addColumn(studyPlans, studyPlans.adviceText);
      }
      if (from < 3) {
        // Contract v7 (#174): personalised study plan.
        await m.addColumn(studyTasks, studyTasks.actualMinutes);
        await m.createTable(studyPreferences);
      }
      if (from < 4) {
        // Contract v9 (#188): lecture files in cloud storage.
        await m.addColumn(sourceFiles, sourceFiles.storagePath);
        await m.addColumn(sourceFiles, sourceFiles.storedAt);
      }
      if (from < 5) {
        // Contract v6 (#140): several sources per course, duplicate lectures.
        await m.createTable(courseSources);
        await m.addColumn(sourceFiles, sourceFiles.courseSourceId);
        await m.addColumn(lectures, lectures.duplicateOf);
        await customStatement(_courseSourcesIndex);
      }
      if (from < 6) {
        // Contract v10 (#179, #264): pinned lectures and break dates. The v1 rebuild above
        // and the v3 createTable already use today's shapes.
        if (from >= 2) {
          await m.addColumn(studyPlans, studyPlans.pinnedLectureIds);
        }
        if (from >= 3) {
          await m.addColumn(studyPreferences, studyPreferences.breakDates);
        }
      }
      if (from < 7) {
        // Concept links, the knowledge graph (#315, contracts §2.16).
        await m.createTable(conceptLinks);
      }
      if (from < 8) {
        // Contract v12 (#338): the linked Moodle account.
        await m.createTable(moodleAccounts);
      }
    },
  );

  static const _courseSourcesIndex =
      'CREATE INDEX course_sources_course_idx ON course_sources (course_id)';

  // Indexes for the screens' queries, the planner and due cards.
  static const _indexes = [
    'CREATE INDEX lectures_course_idx ON lectures (course_id, order_index)',
    'CREATE INDEX source_files_course_idx ON source_files (course_id)',
    'CREATE INDEX source_files_sha_idx ON source_files (sha256)',
    'CREATE INDEX notes_lecture_idx ON notes (lecture_id)',
    'CREATE INDEX flashcards_lecture_idx ON flashcards (lecture_id)',
    'CREATE INDEX flashcards_course_idx ON flashcards (course_id)',
    'CREATE INDEX card_states_due_idx ON card_states (due)',
    'CREATE INDEX review_logs_card_idx ON review_logs (card_id)',
    'CREATE INDEX quiz_questions_lecture_idx ON quiz_questions (lecture_id)',
    'CREATE INDEX quiz_questions_course_idx ON quiz_questions (course_id)',
    'CREATE INDEX quiz_attempts_course_idx ON quiz_attempts (course_id)',
    'CREATE INDEX study_tasks_plan_idx ON study_tasks (plan_id, date)',
  ];
}

/// The open database. Opened on first use and closed with the provider scope.
final appDatabaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase.open();
  ref.onDispose(db.close);
  return db;
});
