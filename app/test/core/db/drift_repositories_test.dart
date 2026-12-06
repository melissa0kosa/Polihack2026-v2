import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/core/db/repositories/drift_courses_repository.dart';
import 'package:study_app/core/db/repositories/drift_notes_repository.dart';
import 'package:study_app/core/db/repositories/drift_quiz_repository.dart';
import 'package:study_app/core/models/course.dart';
import 'package:study_app/core/models/lecture.dart';
import 'package:study_app/core/models/quiz.dart';

void main() {
  late AppDatabase db;
  final now = DateTime.utc(2026, 12, 5, 14);

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
  });
  tearDown(() => db.close());

  Future<void> addCourse(String id, String name, {DateTime? deletedAt}) => db
      .into(db.courses)
      .insert(
        CoursesCompanion.insert(
          id: id,
          name: name,
          source: 'folder',
          color: const Value('#3B82F6'),
          deletedAt: Value(deletedAt),
        ),
      );

  Future<void> addLecture(
    String id,
    String courseId,
    int order, {
    String status = 'pending',
    DateTime? deletedAt,
  }) => db
      .into(db.lectures)
      .insert(
        LecturesCompanion.insert(
          id: id,
          courseId: courseId,
          sourceFileId: 'sf-$id',
          title: 'Lecture $id',
          orderIndex: Value(order),
          status: Value(status),
          outputLanguage: 'en',
          deletedAt: Value(deletedAt),
        ),
      );

  group('schema', () {
    test('creates every contract table', () async {
      final names = db.allTables.map((t) => t.actualTableName).toSet();
      expect(names, {
        'courses',
        'course_sources',
        'source_files',
        'lectures',
        'notes',
        'flashcards',
        'card_states',
        'review_logs',
        'quiz_questions',
        'quiz_attempts',
        'study_plans',
        'study_tasks',
        'study_preferences',
        'concept_links',
        'moodle_accounts',
      });
    });

    test('creates the indexes', () async {
      final rows = await db
          .customSelect(
            "SELECT name FROM sqlite_master WHERE type = 'index' AND name LIKE '%_idx'",
          )
          .get();
      expect(rows, hasLength(13));
    });

    test('rows serialise with the contract column names', () async {
      await addCourse('c1', 'Algorithms');
      final row = await db.select(db.courses).getSingle();
      final json = row.toJson();
      expect(
        json.keys,
        containsAll([
          'id',
          'name',
          'folder_path',
          'moodle_course_id',
          'updated_at',
          'server_updated_at',
        ]),
      );
    });

    test(
      'card state accepts null FSRS values before the first review',
      () async {
        await db
            .into(db.cardStates)
            .insert(
              CardStatesCompanion.insert(
                cardId: 'card1',
                state: 'new',
                due: now,
              ),
            );
        final row = await db.select(db.cardStates).getSingle();
        expect(row.stability, isNull);
        expect(row.difficulty, isNull);
        expect(row.dirty, isFalse);
      },
    );
  });

  group('DriftCoursesRepository', () {
    test('lists live courses sorted by name, ignoring case', () async {
      await addCourse('c1', 'databases');
      await addCourse('c2', 'Algorithms');
      await addCourse('c3', 'Compilers', deletedAt: now);
      final courses = await DriftCoursesRepository(db).watchCourses().first;
      expect(courses.map((c) => c.name), ['Algorithms', 'databases']);
      expect(courses.first.source, CourseSource.folder);
      expect(courses.first.color, '#3B82F6');
    });

    test('empty database gives an empty list, not demo data', () async {
      final repo = DriftCoursesRepository(db);
      expect(await repo.watchCourses().first, isEmpty);
      expect(repo.isDemo, isFalse);
    });

    test('watchCourse returns null for unknown and deleted courses', () async {
      await addCourse('c1', 'Algorithms', deletedAt: now);
      final repo = DriftCoursesRepository(db);
      expect(await repo.watchCourse('c1').first, isNull);
      expect(await repo.watchCourse('nope').first, isNull);
    });

    test('lectures are sorted by order_index and hide deleted ones', () async {
      await addLecture('l2', 'c1', 1);
      await addLecture('l1', 'c1', 0);
      await addLecture('l3', 'c1', 2, deletedAt: now);
      await addLecture('x', 'c2', 0);
      final lectures = await DriftCoursesRepository(db)
          .watchLectures('c1')
          .first;
      expect(lectures.map((l) => l.id), ['l1', 'l2']);
    });

    test('unknown lecture status falls back to pending', () async {
      await addLecture('l1', 'c1', 0, status: 'exploded');
      final lecture = (await DriftCoursesRepository(
        db,
      ).watchLectures('c1').first).single;
      expect(lecture.status, LectureStatus.pending);
      expect(lecture.estimatedMinutes, isNull);
    });

    test('streams emit again when a lecture changes (live status)', () async {
      await addLecture('l1', 'c1', 0, status: 'queued');
      final stream = DriftCoursesRepository(db).watchLectures('c1');
      final statuses = stream.map((ls) => ls.single.status).take(2).toList();
      await Future<void>.delayed(Duration.zero);
      await (db.update(db.lectures)..where((l) => l.id.equals('l1'))).write(
        const LecturesCompanion(
          status: Value('ready'),
          estimatedMinutes: Value(68),
        ),
      );
      expect(await statuses, [LectureStatus.queued, LectureStatus.ready]);
    });
  });

  group('DriftNotesRepository', () {
    Future<void> addNote(
      String id,
      String lang,
      DateTime generatedAt, {
      String content =
          '{"summary":{"text":"Heaps.","citations":[]},"sections":[]}',
      DateTime? deletedAt,
    }) => db
        .into(db.notes)
        .insert(
          NotesCompanion.insert(
            id: id,
            lectureId: 'l1',
            language: lang,
            content: content,
            model: 'claude-sonnet-5-5',
            generatedAt: generatedAt,
            deletedAt: Value(deletedAt),
          ),
        );

    test('null when the lecture has no note yet', () async {
      expect(await DriftNotesRepository(db).watchNote('l1').first, isNull);
    });

    test('prefers the note in the lecture output language', () async {
      await addLecture('l1', 'c1', 0); // output language en
      await addNote('n-en', 'en', now.subtract(const Duration(days: 1)));
      await addNote('n-ro', 'ro', now);
      final note = await DriftNotesRepository(db).watchNote('l1').first;
      expect(note!.id, 'n-en');
      expect(note.content.summary!.text, 'Heaps.');
    });

    test('falls back to the newest note and hides deleted ones', () async {
      await addNote('old', 'ro', now.subtract(const Duration(days: 2)));
      await addNote('new', 'ro', now.subtract(const Duration(days: 1)));
      await addNote('gone', 'ro', now, deletedAt: now);
      final note = await DriftNotesRepository(db).watchNote('l1').first;
      expect(note!.id, 'new');
    });

    test(
      'broken content JSON renders as an empty note instead of crashing',
      () async {
        await addNote('n1', 'en', now, content: 'not json');
        final note = await DriftNotesRepository(db).watchNote('l1').first;
        expect(note!.content.sections, isEmpty);
        expect(note.content.summary, isNull);
      },
    );
  });

  group('DriftQuizRepository', () {
    Future<void> addQuestion(
      String id,
      String lectureId, {
      DateTime? deletedAt,
    }) => db
        .into(db.quizQuestions)
        .insert(
          QuizQuestionsCompanion.insert(
            id: id,
            lectureId: lectureId,
            courseId: 'c1',
            question: 'Where is the min?',
            options: jsonEncode([
              {'id': 'a', 'text': 'root'},
              {'id': 'b', 'text': 'leaf'},
            ]),
            correctOptionId: 'a',
            explanation: 'Heap property.',
            topic: 'Heaps',
            bloomLevel: 'remember',
            difficulty: 'easy',
            deletedAt: Value(deletedAt),
          ),
        );

    test(
      'questions by lecture and by course, without soft-deleted ones',
      () async {
        await addQuestion('q1', 'l1');
        await addQuestion('q2', 'l2');
        await addQuestion('q3', 'l1', deletedAt: now);
        final repo = DriftQuizRepository(db);
        final lectureQs = await repo.watchLectureQuestions('l1').first;
        expect(lectureQs.map((q) => q.id), ['q1']);
        expect(lectureQs.single.options.map((o) => o.text), ['root', 'leaf']);
        expect(lectureQs.single.isAnswerable, isTrue);
        final courseQs = await repo.watchCourseQuestions('c1').first;
        expect(courseQs.map((q) => q.id), unorderedEquals(['q1', 'q2']));
      },
    );

    test(
      'saveAttempt stores the attempt, marks it dirty, and replaces by id',
      () async {
        final repo = DriftQuizRepository(db, clock: () => now);
        final attempt = QuizAttempt.fromAnswers(
          id: 'a1',
          courseId: 'c1',
          startedAt: now.subtract(const Duration(minutes: 5)),
          finishedAt: now,
          answers: const [
            QuizAnswer(
              questionId: 'q1',
              chosenOptionId: 'a',
              correct: true,
              timeMs: 3000,
            ),
            QuizAnswer(
              questionId: 'q2',
              chosenOptionId: 'c',
              correct: false,
              timeMs: 4000,
            ),
          ],
        );
        await repo.saveAttempt(attempt);
        await repo.saveAttempt(
          QuizAttempt.fromAnswers(
            id: 'a1',
            courseId: 'c1',
            startedAt: attempt.startedAt,
            finishedAt: now,
            answers: const [
              QuizAnswer(
                questionId: 'q1',
                chosenOptionId: 'a',
                correct: true,
                timeMs: 3000,
              ),
            ],
          ),
        );

        final saved = (await repo.watchAttempts('c1').first).single;
        expect(saved.score, 1.0);
        expect(saved.answers.single.questionId, 'q1');
        expect(saved.lectureId, isNull);
        expect(saved.startedAt, attempt.startedAt);

        final row = await db.select(db.quizAttempts).getSingle();
        expect(row.dirty, isTrue);
        expect(row.updatedAt.toUtc(), now);
        expect(await repo.watchAttempts('other').first, isEmpty);
      },
    );
  });
}
