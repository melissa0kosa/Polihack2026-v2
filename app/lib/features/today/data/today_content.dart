import '../../../core/models/flashcard.dart';
import '../../../core/models/note.dart';
import '../../../core/models/quiz.dart';
import '../../flashcards/data/demo_flashcards.dart';
import '../../notes/data/demo_notes.dart';
import '../../quiz/data/demo_quiz.dart';

/// Study content for Today. Design playground: the built-in sample lecture,
/// not the local database.
abstract final class TodayContent {
  static const _lecture = 'demo-ads-0';
  static const _course = 'demo-ads';

  static const lectureTitle = 'Binary heaps';

  static final Note note = demoNote(_lecture);

  static final List<Flashcard> cards = demoCards(
    _lecture,
    _course,
  ).take(8).toList();

  static final List<QuizQuestion> questions = demoQuestions(
    lectureId: _lecture,
    courseId: _course,
  ).take(4).toList();
}
