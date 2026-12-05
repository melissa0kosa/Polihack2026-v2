import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/db/database.dart';
import 'package:study_app/core/db/task_time_tracker.dart';

/// Measured study time on plan tasks (contracts §2.12 `actual_minutes`, issue #174).
void main() {
  late AppDatabase db;
  late DateTime now;
  late TaskTimeTracker tracker;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    now = DateTime(2026, 12, 7, 9);
    tracker = TaskTimeTracker(db, clock: () => now);
    await db
        .into(db.studyPlans)
        .insert(
          StudyPlansCompanion.insert(
            id: 'p1',
            courseId: 'c1',
            hoursPerDay: '{}',
            startDate: '2026-12-07',
            fits: true,
            requiredHoursPerDay: 1,
            generatedAt: now,
          ),
        );
  });
  tearDown(() => db.close());

  Future<void> task(
    String id,
    String type, {
    String? lectureId,
    String date = '2026-12-07',
    int minutes = 45,
    DateTime? doneAt,
    int? actual,
    String planId = 'p1',
  }) => db
      .into(db.studyTasks)
      .insert(
        StudyTasksCompanion.insert(
          id: id,
          planId: planId,
          date: date,
          phase: 'learn',
          type: type,
          lectureId: Value(lectureId),
          estimatedMinutes: minutes,
          doneAt: Value(doneAt),
          actualMinutes: Value(actual),
        ),
      );

  Future<StudyTaskRow> row(String id) =>
      (db.select(db.studyTasks)..where((t) => t.id.equals(id))).getSingle();

  /// Advances the clock by [minutes], with an input every minute.
  void study(StudyTimer timer, int minutes) {
    for (var i = 0; i < minutes; i++) {
      now = now.add(const Duration(minutes: 1));
      timer.touch();
    }
  }

  test(
    'active time on the notes goes to the lecture\'s open learn task',
    () async {
      await task('t1', 'learn_lecture', lectureId: 'l1');
      await task('other', 'learn_lecture', lectureId: 'l2');
      final timer = tracker.start(
        StudyActivity.notes,
        courseId: 'c1',
        lectureId: 'l1',
      );
      study(timer, 20);
      await timer.stop();
      final t1 = await row('t1');
      expect(t1.actualMinutes, 20);
      expect(t1.dirty, isTrue);
      expect((await row('other')).actualMinutes, isNull);
    },
  );

  test('pauses over 5 minutes without input do not count', () async {
    await task('t1', 'learn_lecture', lectureId: 'l1');
    final timer = tracker.start(
      StudyActivity.notes,
      courseId: 'c1',
      lectureId: 'l1',
    );
    study(timer, 10);
    now = now.add(const Duration(minutes: 30)); // went away
    timer.touch();
    now = now.add(const Duration(minutes: 4)); // read for 4 min without input
    timer.touch();
    await timer.stop();
    expect((await row('t1')).actualMinutes, 14);
  });

  test(
    'whole minutes are written while studying, so a crash loses little',
    () async {
      await task('t1', 'learn_lecture', lectureId: 'l1');
      final timer = tracker.start(
        StudyActivity.notes,
        courseId: 'c1',
        lectureId: 'l1',
      );
      study(timer, 3);
      await Future<void>.delayed(Duration.zero);
      await pumpEventQueue();
      expect((await row('t1')).actualMinutes, 3);
    },
  );

  test('several visits add up, capped at 4x the estimate', () async {
    await task('t1', 'learn_lecture', lectureId: 'l1', minutes: 10, actual: 15);
    final timer = tracker.start(
      StudyActivity.notes,
      courseId: 'c1',
      lectureId: 'l1',
    );
    study(timer, 20);
    await timer.stop();
    expect((await row('t1')).actualMinutes, 35);

    final again = tracker.start(
      StudyActivity.notes,
      courseId: 'c1',
      lectureId: 'l1',
    );
    study(again, 30);
    await again.stop();
    expect((await row('t1')).actualMinutes, 40);
  });

  test('the earliest open task wins, also when studying ahead', () async {
    await task('later', 'learn_lecture', lectureId: 'l1', date: '2026-12-09');
    await task('next', 'learn_lecture', lectureId: 'l1', date: '2026-12-08');
    await task(
      'done',
      'learn_lecture',
      lectureId: 'l1',
      doneAt: now.subtract(const Duration(days: 1)),
    );
    final timer = tracker.start(
      StudyActivity.notes,
      courseId: 'c1',
      lectureId: 'l1',
    );
    study(timer, 5);
    await timer.stop();
    expect((await row('next')).actualMinutes, 5);
    expect((await row('later')).actualMinutes, isNull);
    expect((await row('done')).actualMinutes, isNull);
  });

  test(
    'right after ticking it off, the time still goes to today\'s task',
    () async {
      await task(
        'yesterday',
        'review_cards',
        date: '2026-12-06',
        doneAt: now.subtract(const Duration(days: 1)),
      );
      await task(
        'today',
        'review_cards',
        doneAt: now.subtract(const Duration(minutes: 1)),
      );
      final timer = tracker.start(StudyActivity.flashcards, courseId: 'c1');
      study(timer, 6);
      await timer.stop();
      expect((await row('today')).actualMinutes, 6);
      expect((await row('yesterday')).actualMinutes, isNull);
    },
  );

  test('a whole-course quiz counts for the mock exam first', () async {
    await task('quiz', 'quiz', lectureId: 'l1');
    await task('course-quiz', 'quiz');
    await task('mock', 'mock_exam', date: '2026-12-10', minutes: 90);
    final timer = tracker.start(StudyActivity.quiz, courseId: 'c1');
    study(timer, 12);
    await timer.stop();
    expect((await row('mock')).actualMinutes, 12);
    expect((await row('course-quiz')).actualMinutes, isNull);
    expect((await row('quiz')).actualMinutes, isNull);

    final lectureQuiz = tracker.start(
      StudyActivity.quiz,
      courseId: 'c1',
      lectureId: 'l1',
    );
    study(lectureQuiz, 7);
    await lectureQuiz.stop();
    expect((await row('quiz')).actualMinutes, 7);
  });

  test(
    'no matching task, a deleted plan or task: nothing is written',
    () async {
      await task('t1', 'learn_lecture', lectureId: 'l1');
      await (db.update(db.studyTasks)..where((t) => t.id.equals('t1'))).write(
        StudyTasksCompanion(deletedAt: Value(now)),
      );
      await db
          .into(db.studyPlans)
          .insert(
            StudyPlansCompanion.insert(
              id: 'gone',
              courseId: 'c1',
              hoursPerDay: '{}',
              startDate: '2026-12-01',
              fits: true,
              requiredHoursPerDay: 1,
              generatedAt: now,
              deletedAt: Value(now),
            ),
          );
      await task('old', 'learn_lecture', lectureId: 'l1', planId: 'gone');
      final timer = tracker.start(
        StudyActivity.notes,
        courseId: 'c1',
        lectureId: 'l1',
      );
      study(timer, 5);
      await timer.stop();
      expect((await row('t1')).actualMinutes, isNull);
      expect((await row('old')).actualMinutes, isNull);
      expect(timer.counted, const Duration(minutes: 5));
    },
  );

  test('stop rounds the rest; touch after stop starts timing again', () async {
    await task('t1', 'learn_lecture', lectureId: 'l1');
    final timer = tracker.start(
      StudyActivity.notes,
      courseId: 'c1',
      lectureId: 'l1',
    );
    now = now.add(const Duration(seconds: 40));
    await timer.stop();
    expect((await row('t1')).actualMinutes, 1);

    now = now.add(const Duration(hours: 2)); // in the background
    timer.touch();
    now = now.add(const Duration(minutes: 2));
    await timer.stop();
    await timer.stop(); // twice is fine
    expect((await row('t1')).actualMinutes, 3);
  });
}
