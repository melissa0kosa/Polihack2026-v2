import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/db/study_plan_repository.dart';
import '../../../core/models/flashcard.dart';
import '../../../core/models/lecture.dart';
import '../../../core/models/note.dart';
import '../../../core/models/quiz.dart';
import '../../courses/data/courses_providers.dart';
import '../../flashcards/data/flashcards_providers.dart';
import '../../notes/data/notes_providers.dart';
import '../../quiz/data/quiz_providers.dart';
import '../../study_plan/data/study_plan_providers.dart';
import '../../../core/planner/planner.dart';

/// Study content for Today's tools (#330): the user's latest processed lecture, with its
/// note, some of its cards and some of its quiz questions.
class TodayContent {
  const TodayContent({
    required this.lecture,
    required this.note,
    required this.cards,
    required this.questions,
  });

  /// Most cards in the Today deck.
  static const maxCards = 8;

  /// Most questions in the quick quiz.
  static const maxQuestions = 4;

  final Lecture lecture;

  /// Null when the lecture has no note on this device yet.
  final Note? note;
  final List<Flashcard> cards;
  final List<QuizQuestion> questions;

  String get lectureTitle => lecture.title;
}

/// The lecture Today studies (#330):
/// 1. the first open task of today's plans whose lecture is ready, so Today
///    follows the study plan;
/// 2. else a ready lecture from a task done today;
/// 3. else the most recently processed `ready` lecture.
/// Null when no lecture is ready yet. Lectures without `processed_at` count
/// as oldest; ties go to the later lecture in its course, then the id, so
/// the choice is stable.
Lecture? pickTodayLecture(
  Iterable<Lecture> lectures, {
  Iterable<StudyTaskView> todayTasks = const [],
}) {
  final ready = {
    for (final l in lectures)
      if (l.status == LectureStatus.ready) l.id: l,
  };
  for (final open in [true, false]) {
    for (final t in todayTasks) {
      if (t.isDone == open) continue;
      if (ready[t.lectureId] case final l?) return l;
    }
  }
  Lecture? best;
  for (final l in ready.values) {
    if (best == null || _compare(l, best) > 0) best = l;
  }
  return best;
}

int _compare(Lecture a, Lecture b) {
  final pa = a.processedAt, pb = b.processedAt;
  if (pa != pb) {
    if (pa == null) return -1;
    if (pb == null) return 1;
    return pa.compareTo(pb);
  }
  final byOrder = a.orderIndex.compareTo(b.orderIndex);
  return byOrder != 0 ? byOrder : a.id.compareTo(b.id);
}

/// Up to [count] of [items] for [day]: lower [priority] first, then a
/// shuffle that is fixed for the day and changes the next, so Today shows a
/// different set each day without reshuffling while you study.
List<T> dailyPick<T>(
  List<T> items,
  int count,
  CalendarDate day, {
  required String Function(T) id,
  int Function(T)? priority,
}) {
  int rank(T item) => _fnv('$day|${id(item)}');
  final sorted = [...items]
    ..sort((a, b) {
      final byPriority = (priority?.call(a) ?? 0).compareTo(
        priority?.call(b) ?? 0,
      );
      return byPriority != 0 ? byPriority : rank(a).compareTo(rank(b));
    });
  return sorted.take(count).toList();
}

/// FNV-1a: a hash that stays the same across runs (String.hashCode may not).
int _fnv(String s) {
  var h = 0x811c9dc5;
  for (final c in s.codeUnits) {
    h = ((h ^ c) * 0x01000193) & 0xffffffff;
  }
  return h;
}

/// Quiz questions first never answered, then last answered wrong, then right.
int questionPriority(QuizQuestion q, Map<String, bool> lastCorrect) =>
    switch (lastCorrect[q.id]) {
      null => 0,
      false => 1,
      true => 2,
    };

/// The course's quiz attempts, for which questions were answered.
final _courseAttemptsProvider =
    StreamProvider.family<List<QuizAttempt>, String>(
      (ref, courseId) =>
          ref.watch(quizRepositoryProvider).watchAttempts(courseId),
    );

/// Today's content from the local data (the demo pack in demo mode); null when no lecture is
/// ready yet. Recomputed when courses, lectures, plans, the note, cards, questions or answers
/// change.
final todayContentProvider = FutureProvider<TodayContent?>((ref) async {
  final now = ref.watch(planClockProvider)();
  final today = CalendarDate.of(now);
  final courses = await ref.watch(coursesProvider.future);
  final lectures = <Lecture>[];
  final todayTasks = <StudyTaskView>[];
  for (final course in courses) {
    lectures.addAll(await ref.watch(lecturesProvider(course.id).future));
    // Not awaited: Today shows content without waiting for plans, and
    // updates when they arrive or change.
    final plan = ref.watch(studyPlanProvider(course.id)).value;
    if (plan != null) todayTasks.addAll(plan.tasksOn(today));
  }
  final lecture = pickTodayLecture(lectures, todayTasks: todayTasks);
  if (lecture == null) return null;

  final note = await ref.watch(noteProvider(lecture.id).future);
  final cards = await ref.watch(courseCardsProvider(lecture.courseId).future);
  final questions = await ref.watch(
    quizQuestionsProvider((courseId: lecture.courseId, lectureId: lecture.id))
        .future,
  );
  final attempts = await ref.watch(
    _courseAttemptsProvider(lecture.courseId).future,
  );
  // The latest answer to each question (attempts in time order).
  final lastCorrect = <String, bool>{};
  for (final a in [
    ...attempts,
  ]..sort((x, y) => x.startedAt.compareTo(y.startedAt))) {
    for (final answer in a.answers) {
      lastCorrect[answer.questionId] = answer.correct;
    }
  }
  return TodayContent(
    lecture: lecture,
    note: note,
    // Due cards first, then the rest; a different set each day.
    cards: dailyPick(
      [
        for (final c in cards)
          if (c.card.lectureId == lecture.id) c,
      ],
      TodayContent.maxCards,
      today,
      id: (c) => c.card.id,
      priority: (c) => c.state == null || !c.state!.due.isAfter(now) ? 0 : 1,
    ).map((c) => c.card).toList(),
    questions: dailyPick(
      questions,
      TodayContent.maxQuestions,
      today,
      id: (q) => q.id,
      priority: (q) => questionPriority(q, lastCorrect),
    ),
  );
});
