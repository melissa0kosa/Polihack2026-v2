import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/db/study_plan_repository.dart';
import 'package:study_app/core/planner/planner.dart';
import 'package:study_app/features/study_plan/data/plan_format.dart';

StudyTaskView task(String type, {String? lectureId, int? cards}) =>
    StudyTaskView(
      id: 't',
      date: CalendarDate(2026, 12, 7),
      phase: 'learn',
      type: type,
      estimatedMinutes: 30,
      lectureId: lectureId,
      cardCount: cards,
    );

void main() {
  test('dates, hours and minutes', () {
    expect(formatDate(CalendarDate(2026, 12, 7)), 'Mon 7 Dec');
    expect(
      formatDate(CalendarDate(2027, 1, 3), thisYear: 2026),
      'Sun 3 Jan 2027',
    );
    expect(formatDate(CalendarDate(2026, 1, 3), thisYear: 2026), 'Sat 3 Jan');
    expect(formatHours(2), '2 h');
    expect(formatHours(1.5), '1.5 h');
    expect(formatMinutes(45), '45 min');
    expect(formatMinutes(60), '1 h');
    expect(formatMinutes(95), '1 h 35 min');
    expect(describeHours(const WeeklyHours.everyDay(2)), '2 h every day');
    expect(
      describeHours(const WeeklyHours(mon: 1, sat: 4.5)),
      'Mon 1 h · Sat 4.5 h',
    );
  });

  test('task titles and where they open', () {
    const titles = {'l1': 'Heaps.pdf'};
    expect(
      taskTitle(task('learn_lecture', lectureId: 'l1'), titles),
      'Learn Heaps.pdf',
    );
    expect(
      taskTitle(task('quiz', lectureId: 'gone'), titles),
      'Quiz on a lecture',
    );
    expect(
      taskTitle(task('review_cards', cards: 1), titles),
      'Review 1 flashcard',
    );
    expect(
      taskTitle(task('review_cards', cards: 34), titles),
      'Review 34 flashcards',
    );
    expect(taskTitle(task('review_cards'), titles), 'Review flashcards');
    expect(taskTitle(task('mock_exam'), titles), 'Mock exam (whole course)');
    expect(taskTitle(task('something_new'), titles), 'Study');

    expect(
      taskRoute('c 1', task('learn_lecture', lectureId: 'l1')),
      '/courses/c%201/lectures/l1',
    );
    expect(
      taskRoute('c', task('quiz', lectureId: 'l1')),
      '/courses/c/lectures/l1/quiz',
    );
    expect(taskRoute('c', task('quiz')), isNull);
    expect(taskRoute('c', task('review_cards')), '/courses/c/review');
    expect(taskRoute('c', task('mock_exam')), '/courses/c/quiz');
    expect(taskRoute('c', task('something_new')), isNull);
  });
}
