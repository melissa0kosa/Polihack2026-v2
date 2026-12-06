import 'dart:convert';

import 'package:drift/drift.dart';

import '../db/course_sources.dart';
import '../db/database.dart';
import '../db/study_preferences_repository.dart';

/// Converts local rows to and from the JSON Supabase sends and accepts (contracts §1):
/// timestamps as ISO 8601 UTC strings, numbers as numbers, and jsonb values (arrays and objects)
/// as JSON text locally.
class SyncSerializer extends ValueSerializer {
  const SyncSerializer();

  @override
  T fromJson<T>(dynamic json) {
    if (json == null) return null as T;
    final probe = <T>[];
    if (probe is List<DateTime?>) {
      return (json is DateTime ? json : DateTime.parse(json as String)).toUtc()
          as T;
    }
    if (probe is List<double?>) return (json as num).toDouble() as T;
    if (probe is List<int?>) return (json as num).toInt() as T;
    // jsonb arrives decoded (List / Map); it is stored as JSON text.
    if (probe is List<String?> && json is! String) return jsonEncode(json) as T;
    return json as T;
  }

  @override
  dynamic toJson<T>(T value) =>
      value is DateTime ? value.toUtc().toIso8601String() : value;
}

/// How one table syncs.
class SyncTable {
  const SyncTable({
    required this.name,
    required this.table,
    required this.fromJson,
    this.key = 'id',
    this.onConflict = 'id',
    this.pushable = true,
    this.jsonColumns = const {},
    this.localOnly = const {},
    this.appColumns,
    this.remoteOwned = const {},
    this.remoteOwnedValues = const {},
    this.localRequestValues = const {},
    this.beforePush,
    this.omitWhenNull = const {},
    this.optional = false,
  });

  /// Table name, the same locally and in Supabase.
  final String name;
  final TableInfo<Table, DataClass> Function(AppDatabase db) table;
  final Insertable<DataClass> Function(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  })
  fromJson;

  /// Local primary key column.
  final String key;

  /// Supabase conflict target for upserts.
  final String onConflict;

  /// False for tables only the worker writes (notes, flashcards, quiz_questions): pull only.
  final bool pushable;

  /// Columns holding jsonb in Supabase and JSON text locally.
  final Set<String> jsonColumns;

  /// Columns that exist only on this device and are never sent (contracts §2.1, §2.2).
  final Set<String> localOnly;

  /// When set, only these columns are pushed (besides the key and sync columns). Used for
  /// `lectures`, where the worker owns the other columns (contracts §2.3).
  final Set<String>? appColumns;

  /// Columns the server owns: always taken from the server, even when the local row has a
  /// newer unpushed edit.
  final Set<String> remoteOwned;

  /// Columns the server owns only while they hold one of the listed values. Used for a
  /// lecture's `status`: `processing` / `ready` / `failed` come from the worker and must win
  /// over a stale local edit, while `pending` / `queued` may come from the app (contracts §2.3).
  final Map<String, Set<Object?>> remoteOwnedValues;

  /// Local values that are a deliberate request and beat [remoteOwnedValues] while unpushed:
  /// a lecture set back to `pending` (a retry, a changed file, a job the worker lost) must
  /// reach the server even though the server still says `failed` or `ready` (#100). A stale
  /// `queued` still loses.
  final Map<String, Set<Object?>> localRequestValues;

  /// Runs before this table's dirty rows are read for a push, e.g. to fold rows the server
  /// would reject into one it accepts (`study_preferences`, #247).
  final Future<void> Function(AppDatabase db)? beforePush;

  /// Columns left out of a push while null, so a server without them (older migration) still
  /// accepts the row: PostgREST rejects unknown columns even when they are null.
  final Set<String> omitWhenNull;

  /// True for a table the server may not have yet (its migration not applied): a failed pull
  /// is skipped instead of stopping the whole sync round, and pushes are retried later.
  final bool optional;

  /// Turns a local row into the JSON pushed to Supabase.
  Map<String, Object?> toRemote(DataClass row) {
    final json = row.toJson(serializer: const SyncSerializer());
    json
      ..remove('dirty')
      ..remove('server_updated_at')
      ..removeWhere((k, _) => localOnly.contains(k))
      ..removeWhere((k, v) => v == null && omitWhenNull.contains(k));
    final allowed = appColumns;
    if (allowed != null) {
      const always = {'created_at', 'updated_at', 'deleted_at'};
      json.removeWhere(
        (k, _) => k != key && !always.contains(k) && !allowed.contains(k),
      );
    }
    // The app may set a lecture's status only to pending or queued (contracts §2.3). Any other
    // value came from the worker, so it is left out rather than pushed back.
    if (name == 'lectures' && !{'pending', 'queued'}.contains(json['status'])) {
      json.remove('status');
    }
    for (final column in jsonColumns) {
      final value = json[column];
      if (value is String) json[column] = jsonDecode(value);
    }
    return json;
  }
}

/// Tables in push order: parents before children, so the server's foreign keys are satisfied.
final List<SyncTable> syncTables = [
  SyncTable(
    name: 'courses',
    table: (db) => db.courses,
    fromJson: CourseRow.fromJson,
    localOnly: const {'folder_path'},
  ),
  SyncTable(
    name: 'course_sources',
    table: (db) => db.courseSources,
    fromJson: CourseSourceRow.fromJson,
    localOnly: const {'folder_path'},
    // Courses from builds before contract v6 get their first source here (#140).
    beforePush: CourseSourcesRepository.ensureFirstSources,
    optional: true,
  ),
  SyncTable(
    name: 'source_files',
    table: (db) => db.sourceFiles,
    fromJson: SourceFileRow.fromJson,
    localOnly: const {'local_path'},
    omitWhenNull: const {'course_source_id'},
    beforePush: CourseSourcesRepository.linkFiles,
  ),
  SyncTable(
    name: 'lectures',
    table: (db) => db.lectures,
    fromJson: LectureRow.fromJson,
    appColumns: const {
      'course_id',
      'source_file_id',
      'title',
      'order_index',
      'output_language',
      'status',
    },
    remoteOwned: const {
      'job_id',
      'error_code',
      'source_language',
      'slide_count',
      'duration_sec',
      'estimated_minutes',
      'processed_at',
      'suggested_title',
      'duplicate_of',
    },
    remoteOwnedValues: const {
      'status': {'processing', 'ready', 'failed', 'duplicate'},
    },
    localRequestValues: const {
      'status': {'pending'},
    },
  ),
  SyncTable(
    name: 'notes',
    table: (db) => db.notes,
    fromJson: NoteRow.fromJson,
    pushable: false,
    jsonColumns: const {'content'},
  ),
  SyncTable(
    name: 'concept_links',
    table: (db) => db.conceptLinks,
    fromJson: ConceptLinkRow.fromJson,
    pushable: false,
    jsonColumns: const {'evidence'},
    // A server without the #315 migration: skip it instead of stopping sync.
    optional: true,
  ),
  SyncTable(
    name: 'flashcards',
    table: (db) => db.flashcards,
    fromJson: FlashcardRow.fromJson,
    pushable: false,
    jsonColumns: const {'citations'},
  ),
  SyncTable(
    name: 'card_states',
    table: (db) => db.cardStates,
    fromJson: CardStateRow.fromJson,
    key: 'card_id',
    onConflict: 'user_id,card_id',
  ),
  SyncTable(
    name: 'review_logs',
    table: (db) => db.reviewLogs,
    fromJson: ReviewLogRow.fromJson,
  ),
  SyncTable(
    name: 'quiz_questions',
    table: (db) => db.quizQuestions,
    fromJson: QuizQuestionRow.fromJson,
    pushable: false,
    jsonColumns: const {'options', 'citations'},
  ),
  SyncTable(
    name: 'quiz_attempts',
    table: (db) => db.quizAttempts,
    fromJson: QuizAttemptRow.fromJson,
    jsonColumns: const {'answers'},
  ),
  SyncTable(
    name: 'study_plans',
    table: (db) => db.studyPlans,
    fromJson: StudyPlanRow.fromJson,
    jsonColumns: const {'hours_per_day', 'adjustments', 'pinned_lecture_ids'},
  ),
  SyncTable(
    name: 'study_tasks',
    table: (db) => db.studyTasks,
    fromJson: StudyTaskRow.fromJson,
  ),
  SyncTable(
    name: 'study_preferences',
    table: (db) => db.studyPreferences,
    fromJson: StudyPreferencesRow.fromJson,
    jsonColumns: const {'rest_days', 'break_dates'},
    // One live row per user on the server (#247).
    beforePush: StudyPreferencesRepository.mergeDuplicates,
  ),
  SyncTable(
    name: 'moodle_accounts',
    table: (db) => db.moodleAccounts,
    fromJson: MoodleAccountRow.fromJson,
    // Written only by link_moodle_account / unlink_moodle_account (contracts §2.18).
    pushable: false,
    optional: true,
  ),
];
