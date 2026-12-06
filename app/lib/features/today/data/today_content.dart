import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/flashcard.dart';
import '../../../core/models/lecture.dart';
import '../../../core/models/note.dart';
import '../../../core/models/quiz.dart';
import '../../courses/data/courses_providers.dart';
import '../../flashcards/data/flashcards_providers.dart';
import '../../notes/data/notes_providers.dart';
import '../../quiz/data/quiz_providers.dart';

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

/// The lecture Today studies: the most recently processed `ready` one, or null when no
/// lecture is ready yet. Lectures without `processed_at` count as oldest; ties go to the
/// later lecture in its course, then the id, so the choice is stable.
Lecture? pickTodayLecture(Iterable<Lecture> lectures) {
  Lecture? best;
  for (final l in lectures) {
    if (l.status != LectureStatus.ready) continue;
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

/// Today's content from the local data (the demo pack in demo mode); null when no lecture is
/// ready yet. Recomputed when courses, lectures, the note, cards or questions change.
final todayContentProvider = FutureProvider<TodayContent?>((ref) async {
  final courses = await ref.watch(coursesProvider.future);
  final lectures = [
    for (final course in courses)
      ...await ref.watch(lecturesProvider(course.id).future),
  ];
  final lecture = pickTodayLecture(lectures);
  if (lecture == null) return null;

  final note = await ref.watch(noteProvider(lecture.id).future);
  final cards = await ref.watch(courseCardsProvider(lecture.courseId).future);
  final questions = await ref.watch(
    quizQuestionsProvider((courseId: lecture.courseId, lectureId: lecture.id))
        .future,
  );
  return TodayContent(
    lecture: lecture,
    note: note,
    cards: [
      for (final c in cards)
        if (c.card.lectureId == lecture.id) c.card,
    ].take(TodayContent.maxCards).toList(),
    questions: questions.take(TodayContent.maxQuestions).toList(),
  );
});
