import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/models/course.dart';
import 'package:study_app/core/models/lecture.dart';
import 'package:study_app/features/courses/data/courses_providers.dart';
import 'package:study_app/features/courses/data/in_memory_courses_repository.dart';
import 'package:study_app/features/flashcards/data/demo_flashcards.dart';
import 'package:study_app/features/flashcards/data/flashcards_providers.dart';
import 'package:study_app/features/flashcards/data/flashcards_repository.dart';
import 'package:study_app/features/notes/data/demo_notes.dart';
import 'package:study_app/features/notes/data/notes_providers.dart';
import 'package:study_app/features/notes/data/notes_repository.dart';
import 'package:study_app/features/quiz/data/demo_quiz.dart';
import 'package:study_app/features/quiz/data/quiz_providers.dart';
import 'package:study_app/features/quiz/data/quiz_repository.dart';
import 'package:study_app/features/today/data/today_content.dart';
import 'package:study_app/features/study_plan/data/study_plan_providers.dart';
import 'package:study_app/core/db/study_plan_repository.dart';

Lecture _lecture(
  String id,
  String courseId, {
  LectureStatus status = LectureStatus.ready,
  DateTime? processedAt,
}) => Lecture(
  id: id,
  courseId: courseId,
  sourceFileId: 'f-$id',
  title: 'Lecture $id',
  orderIndex: 0,
  status: status,
  outputLanguage: 'en',
  processedAt: processedAt,
);

ProviderContainer _container({
  required List<Course> courses,
  required List<Lecture> lectures,
  NotesRepository? notes,
  FlashcardsRepository? cards,
  QuizRepository? quiz,
  Map<String, StudyPlanView> plans = const {},
}) {
  final container = ProviderContainer(
    overrides: [
      coursesRepositoryProvider.overrideWithValue(
        InMemoryCoursesRepository(courses: courses, lectures: lectures),
      ),
      notesRepositoryProvider.overrideWithValue(
        notes ?? InMemoryNotesRepository(),
      ),
      flashcardsRepositoryProvider.overrideWithValue(
        cards ?? InMemoryFlashcardsRepository(),
      ),
      quizRepositoryProvider.overrideWithValue(
        quiz ?? InMemoryQuizRepository(),
      ),
      studyPlanProvider.overrideWith(
        (ref, courseId) => Stream.value(plans[courseId]),
      ),
      planClockProvider.overrideWithValue(() => DateTime(2026, 12, 6, 9)),
    ],
  );
  addTearDown(container.dispose);
  // Riverpod pauses providers nothing listens to, as a screen would.
  container.listen(todayContentProvider, (_, _) {});
  return container;
}

void main() {
  test(
    'takes the latest ready lecture across courses, with its own content',
    () async {
      final container = _container(
        courses: const [
          Course(id: 'c1', name: 'One'),
          Course(id: 'c2', name: 'Two'),
        ],
        lectures: [
          _lecture('old', 'c1', processedAt: DateTime.utc(2026, 12, 1)),
          _lecture('new', 'c2', processedAt: DateTime.utc(2026, 12, 4)),
          _lecture('queued', 'c1', status: LectureStatus.queued),
        ],
        notes: InMemoryNotesRepository([demoNote('old'), demoNote('new')]),
        cards: InMemoryFlashcardsRepository(
          cards: [...demoCards('old', 'c2'), ...demoCards('new', 'c2')],
        ),
        quiz: InMemoryQuizRepository(
          questions: [
            ...demoQuestions(lectureId: 'old', courseId: 'c2'),
            ...demoQuestions(lectureId: 'new', courseId: 'c2'),
          ],
        ),
      );

      final content = await container.read(todayContentProvider.future);

      expect(content?.lecture.id, 'new');
      expect(content?.lectureTitle, 'Lecture new');
      expect(content?.note?.lectureId, 'new');
      expect(content!.cards, isNotEmpty);
      expect(content.cards.length, lessThanOrEqualTo(TodayContent.maxCards));
      expect(content.cards.every((c) => c.lectureId == 'new'), isTrue);
      expect(content.questions, isNotEmpty);
      expect(
        content.questions.length,
        lessThanOrEqualTo(TodayContent.maxQuestions),
      );
      expect(content.questions.every((q) => q.lectureId == 'new'), isTrue);
    },
  );

  test('null when no lecture is ready, even with courses', () async {
    final container = _container(
      courses: const [Course(id: 'c1', name: 'One')],
      lectures: [_lecture('p', 'c1', status: LectureStatus.pending)],
    );
    expect(await container.read(todayContentProvider.future), isNull);
  });

  test('a ready lecture without note, cards or questions', () async {
    final container = _container(
      courses: const [Course(id: 'c1', name: 'One')],
      lectures: [_lecture('l', 'c1')],
    );
    final content = await container.read(todayContentProvider.future);
    expect(content?.lecture.id, 'l');
    expect(content?.note, isNull);
    expect(content?.cards, isEmpty);
    expect(content?.questions, isEmpty);
  });
}
