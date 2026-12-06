import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/db/study_plan_repository.dart';
import 'package:study_app/core/models/course.dart';
import 'package:study_app/core/models/lecture.dart';
import 'package:study_app/core/models/quiz.dart';
import 'package:study_app/core/planner/planner.dart';
import 'package:study_app/features/courses/data/courses_providers.dart';
import 'package:study_app/features/courses/data/in_memory_courses_repository.dart';
import 'package:study_app/features/flashcards/data/flashcards_providers.dart';
import 'package:study_app/features/flashcards/data/flashcards_repository.dart';
import 'package:study_app/features/notes/data/notes_providers.dart';
import 'package:study_app/features/notes/data/notes_repository.dart';
import 'package:study_app/features/quiz/data/quiz_providers.dart';
import 'package:study_app/features/quiz/data/quiz_repository.dart';
import 'package:study_app/features/study_plan/data/study_plan_providers.dart';
import 'package:study_app/features/today/data/today_content.dart';

final today = CalendarDate(2026, 12, 6);

Lecture lecture(String id, {DateTime? processedAt, bool ready = true}) =>
    Lecture(
      id: id,
      courseId: 'c',
      sourceFileId: 'f-$id',
      title: 'Lecture $id',
      orderIndex: 0,
      status: ready ? LectureStatus.ready : LectureStatus.queued,
      outputLanguage: 'en',
      processedAt: processedAt,
    );

StudyTaskView task(String id, String? lectureId, {bool done = false}) =>
    StudyTaskView(
      id: id,
      date: today,
      phase: 'learn',
      type: 'learn',
      estimatedMinutes: 30,
      lectureId: lectureId,
      doneAt: done ? DateTime(2026, 12, 6, 8) : null,
    );

QuizQuestion question(String id) => QuizQuestion(
  id: id,
  lectureId: 'l',
  courseId: 'c',
  topic: 't',
  question: 'Q $id',
  options: const [QuizOption(id: 'a', text: 'A')],
  correctOptionId: 'a',
  explanation: '',
);

void main() {
  group('pickTodayLecture', () {
    final lectures = [
      lecture('old', processedAt: DateTime.utc(2026, 12, 1)),
      lecture('planned', processedAt: DateTime.utc(2026, 11, 1)),
      lecture('latest', processedAt: DateTime.utc(2026, 12, 5)),
      lecture('queued', ready: false),
    ];

    test("today's open plan task wins over the latest lecture", () {
      expect(
        pickTodayLecture(lectures, todayTasks: [task('t', 'planned')])?.id,
        'planned',
      );
    });

    test('open tasks before done ones; unready lectures are skipped', () {
      expect(
        pickTodayLecture(
          lectures,
          todayTasks: [
            task('a', 'old', done: true),
            task('b', 'queued'),
            task('c', 'planned'),
          ],
        )?.id,
        'planned',
      );
      expect(
        pickTodayLecture(
          lectures,
          todayTasks: [task('a', 'old', done: true)],
        )?.id,
        'old',
      );
    });

    test('no usable task: the latest processed lecture', () {
      expect(
        pickTodayLecture(lectures, todayTasks: [task('r', null)])?.id,
        'latest',
      );
    });
  });

  group('dailyPick', () {
    final items = [for (var i = 0; i < 30; i++) 'q$i'];

    test('same set all day, a different one the next day', () {
      final a = dailyPick(items, 4, today, id: (s) => s);
      expect(dailyPick(items, 4, today, id: (s) => s), a);
      final b = dailyPick(items, 4, today.addDays(1), id: (s) => s);
      expect(b, isNot(a));
      expect(a.toSet().length, 4);
    });

    test('not just the first ones', () {
      final picks = {
        for (var d = 0; d < 7; d++)
          ...dailyPick(items, 4, today.addDays(d), id: (s) => s),
      };
      expect(picks.length, greaterThan(10));
    });

    test('lower priority first', () {
      final pick = dailyPick(
        items,
        3,
        today,
        id: (s) => s,
        priority: (s) => ['q7', 'q20', 'q3'].contains(s) ? 0 : 1,
      );
      expect(pick.toSet(), {'q7', 'q20', 'q3'});
    });
  });

  test('question priority: unanswered, then wrong, then right', () {
    final last = {'w': false, 'r': true};
    expect(questionPriority(question('n'), last), 0);
    expect(questionPriority(question('w'), last), 1);
    expect(questionPriority(question('r'), last), 2);
  });

  test("Today uses the plan's lecture and skips answered questions", () async {
    final questions = [
      for (var i = 0; i < 6; i++)
        QuizQuestion(
          id: 'p$i',
          lectureId: 'planned',
          courseId: 'c',
          topic: 't',
          question: 'Q $i',
          options: const [QuizOption(id: 'a', text: 'A')],
          correctOptionId: 'a',
          explanation: '',
        ),
    ];
    final plan = StudyPlanView(
      id: 'p',
      courseId: 'c',
      hoursPerDay: const WeeklyHours.everyDay(2),
      startDate: today,
      fits: true,
      requiredHoursPerDay: 1,
      generatedAt: DateTime(2026),
      tasks: [task('t', 'planned')],
    );
    final container = ProviderContainer(
      overrides: [
        coursesRepositoryProvider.overrideWithValue(
          InMemoryCoursesRepository(
            courses: const [Course(id: 'c', name: 'C')],
            lectures: [
              lecture('planned', processedAt: DateTime.utc(2026, 11, 1)),
              lecture('latest', processedAt: DateTime.utc(2026, 12, 5)),
            ],
          ),
        ),
        notesRepositoryProvider.overrideWithValue(InMemoryNotesRepository()),
        flashcardsRepositoryProvider.overrideWithValue(
          InMemoryFlashcardsRepository(),
        ),
        quizRepositoryProvider.overrideWithValue(
          InMemoryQuizRepository(
            questions: questions,
            attempts: [
              QuizAttempt(
                id: 'a1',
                courseId: 'c',
                startedAt: DateTime.utc(2026, 12, 1),
                score: 1,
                answers: [
                  for (final id in ['p0', 'p1'])
                    QuizAnswer(
                      questionId: id,
                      chosenOptionId: 'a',
                      correct: true,
                      timeMs: 1000,
                    ),
                ],
              ),
            ],
          ),
        ),
        studyPlanProvider.overrideWith((ref, _) => Stream.value(plan)),
        planClockProvider.overrideWithValue(() => DateTime(2026, 12, 6, 9)),
      ],
    );
    addTearDown(container.dispose);
    container.listen(todayContentProvider, (_, _) {});
    await container.read(studyPlanProvider('c').future);
    final content = await container.read(todayContentProvider.future);
    expect(content?.lecture.id, 'planned');
    expect(content!.questions.map((q) => q.id).toSet(), {
      'p2',
      'p3',
      'p4',
      'p5',
    }, reason: 'the four never answered come first');
  });
}
