import 'package:drift/drift.dart';

// Local tables mirroring docs/contracts.md §2 (contract version 2).
//
// * Column names are the contract's snake_case names (drift derives them from the getters).
// * Enums are stored as their contract strings, and nested JSON (citations, note content, quiz
//   options and answers, hours_per_day) as JSON text, so rows can be sent to Supabase unchanged.
// * There are no foreign keys: sync can deliver rows in any order (e.g. a lecture before its
//   course), and deletes are soft (deleted_at).
// * `user_id` is not stored: the local database belongs to the signed-in user.

/// Sync columns on every table (contracts §1).
mixin SyncColumns on Table {
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();

  /// Last write on any device. Conflict rule: the newest `updated_at` wins.
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();

  /// Soft delete. Rows are never hard-deleted.
  DateTimeColumn get deletedAt => dateTime().nullable()();

  /// Set by Supabase. Null until the row has been pulled from the server.
  DateTimeColumn get serverUpdatedAt => dateTime().nullable()();

  /// Local only: true when the row changed here and has not been pushed yet.
  BoolColumn get dirty => boolean().withDefault(const Constant(false))();
}

/// §2.1
@DataClassName('CourseRow')
class Courses extends Table with SyncColumns {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get code => text().nullable()();
  TextColumn get source => text()();

  /// Local only, never synced.
  TextColumn get folderPath => text().nullable()();
  TextColumn get moodleSiteUrl => text().nullable()();
  IntColumn get moodleCourseId => integer().nullable()();
  TextColumn get color => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// §2.13: where a course's files come from. A course has zero or more sources.
@DataClassName('CourseSourceRow')
class CourseSources extends Table with SyncColumns {
  TextColumn get id => text()();
  TextColumn get courseId => text()();

  /// `folder` | `moodle`.
  TextColumn get kind => text()();
  TextColumn get name => text()();

  /// `kind = folder`: the watched folder on this device. Local only, never synced.
  TextColumn get folderPath => text().nullable()();
  TextColumn get moodleSiteUrl => text().nullable()();
  IntColumn get moodleCourseId => integer().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// §2.2
@DataClassName('SourceFileRow')
class SourceFiles extends Table with SyncColumns {
  TextColumn get id => text()();
  TextColumn get courseId => text()();

  /// The source it was found in (§2.13); null for `origin = upload` and for files made by
  /// builds before contract v6. Not pushed while null (older servers lack the column).
  TextColumn get courseSourceId => text().nullable()();
  TextColumn get lectureId => text().nullable()();
  TextColumn get origin => text()();
  TextColumn get fileName => text()();
  TextColumn get mimeType => text()();
  IntColumn get sizeBytes => integer()();
  TextColumn get sha256 => text()();

  /// Local only, never synced.
  TextColumn get localPath => text().nullable()();
  TextColumn get moodleFileUrl => text().nullable()();
  DateTimeColumn get fileModifiedAt => dateTime()();

  /// Cloud copy in the `lecture-files` bucket, `{user_id}/{sha256}`; null = not in the cloud
  /// (contract v9 §2.17, #188).
  TextColumn get storagePath => text().nullable()();

  /// When the cloud copy was confirmed; set together with [storagePath].
  DateTimeColumn get storedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// §2.3
@DataClassName('LectureRow')
class Lectures extends Table with SyncColumns {
  TextColumn get id => text()();
  TextColumn get courseId => text()();
  TextColumn get sourceFileId => text()();
  TextColumn get title => text()();
  IntColumn get orderIndex => integer().withDefault(const Constant(0))();
  TextColumn get status => text().withDefault(const Constant('pending'))();
  TextColumn get jobId => text().nullable()();
  TextColumn get errorCode => text().nullable()();
  TextColumn get sourceLanguage => text().nullable()();
  TextColumn get outputLanguage => text()();
  IntColumn get slideCount => integer().nullable()();
  RealColumn get durationSec => real().nullable()();
  IntColumn get estimatedMinutes => integer().nullable()();
  DateTimeColumn get processedAt => dateTime().nullable()();
  TextColumn get suggestedTitle => text().nullable()();

  /// Set by the worker with `status = duplicate`: the lecture with the same content (§2.3).
  TextColumn get duplicateOf => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// §2.16 (#315). Links between key concepts of a course: the knowledge graph. Written by the
/// worker; read-only in the app.
@DataClassName('ConceptLinkRow')
class ConceptLinks extends Table with SyncColumns {
  TextColumn get id => text()();
  TextColumn get courseId => text()();
  TextColumn get fromLectureId => text()();

  /// `key_concepts[].id` in that lecture's note.
  TextColumn get fromConceptId => text()();
  TextColumn get toLectureId => text()();
  TextColumn get toConceptId => text()();

  /// `prerequisite`, `part_of`, `related` or `same_as`.
  TextColumn get type => text()();

  /// Citation as JSON text, or null.
  TextColumn get evidence => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// §2.5. Written by the worker; read-only in the app.
@DataClassName('NoteRow')
class Notes extends Table with SyncColumns {
  TextColumn get id => text()();
  TextColumn get lectureId => text()();
  TextColumn get language => text()();

  /// NoteContent as JSON text.
  TextColumn get content => text()();
  BoolColumn get verified => boolean().withDefault(const Constant(false))();
  TextColumn get model => text()();
  DateTimeColumn get generatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

/// §2.6. Written by the worker; read-only in the app.
@DataClassName('FlashcardRow')
class Flashcards extends Table with SyncColumns {
  TextColumn get id => text()();
  TextColumn get lectureId => text()();
  TextColumn get courseId => text()();
  TextColumn get front => text()();
  TextColumn get back => text()();
  TextColumn get conceptId => text().nullable()();
  TextColumn get bloomLevel => text()();

  /// Citation[] as JSON text.
  TextColumn get citations => text().withDefault(const Constant('[]'))();

  @override
  Set<Column> get primaryKey => {id};
}

/// §2.7. FSRS state, one row per card. Keyed by card_id (the user is implicit).
@DataClassName('CardStateRow')
class CardStates extends Table with SyncColumns {
  TextColumn get cardId => text()();
  TextColumn get state => text()();
  DateTimeColumn get due => dateTime()();

  /// Null before the first review.
  RealColumn get stability => real().nullable()();

  /// Null before the first review.
  RealColumn get difficulty => real().nullable()();
  IntColumn get scheduledDays => integer().withDefault(const Constant(0))();
  IntColumn get reps => integer().withDefault(const Constant(0))();
  IntColumn get lapses => integer().withDefault(const Constant(0))();
  IntColumn get step => integer().nullable()();
  DateTimeColumn get lastReview => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {cardId};
}

/// §2.8
@DataClassName('ReviewLogRow')
class ReviewLogs extends Table with SyncColumns {
  TextColumn get id => text()();
  TextColumn get cardId => text()();
  IntColumn get rating => integer()();
  TextColumn get stateBefore => text()();
  DateTimeColumn get reviewedAt => dateTime()();
  IntColumn get durationMs => integer()();

  @override
  Set<Column> get primaryKey => {id};
}

/// §2.9. Written by the worker; read-only in the app.
@DataClassName('QuizQuestionRow')
class QuizQuestions extends Table with SyncColumns {
  TextColumn get id => text()();
  TextColumn get lectureId => text()();
  TextColumn get courseId => text()();
  TextColumn get question => text()();

  /// `[{id, text}]` as JSON text.
  TextColumn get options => text()();
  TextColumn get correctOptionId => text()();
  TextColumn get explanation => text()();
  TextColumn get topic => text()();
  TextColumn get conceptId => text().nullable()();
  TextColumn get bloomLevel => text()();
  TextColumn get difficulty => text()();

  /// Citation[] as JSON text.
  TextColumn get citations => text().withDefault(const Constant('[]'))();

  @override
  Set<Column> get primaryKey => {id};
}

/// §2.10
@DataClassName('QuizAttemptRow')
class QuizAttempts extends Table with SyncColumns {
  TextColumn get id => text()();
  TextColumn get courseId => text()();

  /// Null for a whole-course quiz.
  TextColumn get lectureId => text().nullable()();
  DateTimeColumn get startedAt => dateTime()();
  DateTimeColumn get finishedAt => dateTime().nullable()();

  /// `[{question_id, chosen_option_id, correct, time_ms}]` as JSON text.
  TextColumn get answers => text().withDefault(const Constant('[]'))();
  RealColumn get score => real().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {id};
}

/// §2.11
@DataClassName('StudyPlanRow')
class StudyPlans extends Table with SyncColumns {
  TextColumn get id => text()();
  TextColumn get courseId => text()();

  /// `exam` | `catch_up` | `keep_up` | `revise` (contracts §2.11, v4).
  TextColumn get goal => text().withDefault(const Constant('exam'))();

  /// Calendar date, `YYYY-MM-DD`. Set exactly when [goal] is `exam`.
  TextColumn get examDate => text().nullable()();

  /// Calendar date, `YYYY-MM-DD`: "caught up by" / "revised by". Null for `exam` and `keep_up`.
  TextColumn get targetDate => text().nullable()();

  /// `{mon .. sun}` hours as JSON text.
  TextColumn get hoursPerDay => text()();

  /// Calendar date, `YYYY-MM-DD`.
  TextColumn get startDate => text()();
  BoolColumn get fits => boolean()();
  RealColumn get requiredHoursPerDay => real()();
  DateTimeColumn get generatedAt => dateTime()();

  /// Reason codes `[{code, …}]` as JSON text (contracts §2.11, v7).
  TextColumn get adjustments => text().withDefault(const Constant('[]'))();

  /// The AI's suggestion from `POST /v1/plan/advice`, at most 300 characters (v7).
  TextColumn get adviceText => text().nullable()();

  /// Lectures the student chose to "Plan it anyway": triage never drops them. Uuids as a
  /// JSON array (contracts §2.11, v10).
  TextColumn get pinnedLectureIds => text().withDefault(const Constant('[]'))();

  @override
  Set<Column> get primaryKey => {id};
}

/// §2.12
@DataClassName('StudyTaskRow')
class StudyTasks extends Table with SyncColumns {
  TextColumn get id => text()();
  TextColumn get planId => text()();

  /// Calendar date, `YYYY-MM-DD`.
  TextColumn get date => text()();
  TextColumn get phase => text()();
  TextColumn get type => text()();
  TextColumn get lectureId => text().nullable()();
  IntColumn get cardCount => integer().nullable()();
  IntColumn get estimatedMinutes => integer()();
  DateTimeColumn get doneAt => dateTime().nullable()();

  /// Time actually spent, measured by the app (contracts §2.12, v7). Null = not measured.
  IntColumn get actualMinutes => integer().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// §2.15: how the student likes to study. One row per user; no row means all defaults.
@DataClassName('StudyPreferencesRow')
class StudyPreferences extends Table with SyncColumns {
  TextColumn get id => text()();
  IntColumn get sessionMinutes => integer().withDefault(const Constant(45))();
  IntColumn get breakMinutes => integer().withDefault(const Constant(10))();

  /// Weekdays `mon` … `sun` as a JSON array.
  TextColumn get restDays => text().withDefault(const Constant('[]'))();

  /// `"HH:MM"`, local time. Null = `"18:00"`.
  TextColumn get preferredTime => text().nullable()();

  /// `course_order` | `hardest_first`.
  TextColumn get taskOrder =>
      text().withDefault(const Constant('course_order'))();

  /// `balanced` | `more_cards` | `more_quizzes`.
  TextColumn get mix => text().withDefault(const Constant('balanced'))();
  BoolColumn get adaptToActivity =>
      boolean().withDefault(const Constant(true))();
  BoolColumn get aiAdvice => boolean().withDefault(const Constant(false))();

  /// Specific days off, `YYYY-MM-DD` as a JSON array (contracts §2.15, v10).
  TextColumn get breakDates => text().withDefault(const Constant('[]'))();

  @override
  Set<Column> get primaryKey => {id};
}

/// §2.18 (contract v12): the Moodle account linked to this Sparq account. Identity only, never
/// the token or password. Written on the server by `link_moodle_account`; pulled only.
@DataClassName('MoodleAccountRow')
class MoodleAccounts extends Table with SyncColumns {
  TextColumn get id => text()();
  TextColumn get siteUrl => text()();
  TextColumn get siteName => text().nullable()();
  IntColumn get moodleUserId => integer()();
  TextColumn get username => text()();
  TextColumn get fullName => text().nullable()();
  DateTimeColumn get linkedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}
