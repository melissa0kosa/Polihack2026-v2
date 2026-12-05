import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:study_app/app/app.dart';
import 'package:study_app/core/models/citation.dart';
import 'package:study_app/core/models/course.dart';
import 'package:study_app/core/models/lecture.dart';
import 'package:study_app/core/models/quiz.dart';
import 'package:study_app/features/chat/chat_feature.dart';
import 'package:study_app/features/courses/data/courses_providers.dart';
import 'package:study_app/features/courses/data/in_memory_courses_repository.dart';
import 'package:study_app/features/notes/data/demo_notes.dart';
import 'package:study_app/features/notes/data/notes_providers.dart';
import 'package:study_app/features/notes/data/notes_repository.dart';
import 'package:study_app/features/quiz/data/quiz_providers.dart';
import 'package:study_app/features/quiz/data/quiz_repository.dart';
import 'package:study_app/features/quiz/widgets/question_view.dart';

QuizQuestion question(
  String id, {
  String lecture = 'l1',
  String correct = 'a',
  String topic = 'Heaps',
}) => QuizQuestion(
  id: id,
  lectureId: lecture,
  courseId: 'c',
  question: 'Question $id?',
  options: const [
    QuizOption(id: 'a', text: 'Alpha'),
    QuizOption(id: 'b', text: 'Beta'),
    QuizOption(id: 'c', text: 'Gamma'),
    QuizOption(id: 'd', text: 'Delta'),
  ],
  correctOptionId: correct,
  explanation: 'Explanation for $id.',
  topic: topic,
  citations: [Citation(lectureId: lecture, slide: 7)],
);

Lecture lecture(String id, LectureStatus status) => Lecture(
  id: id,
  courseId: 'c',
  sourceFileId: 'f-$id',
  title: '$id.pdf',
  orderIndex: 0,
  status: status,
  outputLanguage: 'en',
);

/// Saves fail until [failures] runs out.
class FlakyQuizRepository extends InMemoryQuizRepository {
  FlakyQuizRepository({super.questions, this.failures = 1});

  int failures;

  @override
  Future<void> saveAttempt(QuizAttempt attempt) {
    if (failures > 0) {
      failures--;
      return Future.error(Exception('disk full'));
    }
    return super.saveAttempt(attempt);
  }
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  late InMemoryCoursesRepository courses;
  late InMemoryNotesRepository notes;
  late InMemoryQuizRepository quiz;

  setUp(() {
    courses = InMemoryCoursesRepository(
      courses: const [Course(id: 'c', name: 'Algorithms')],
      lectures: [
        lecture('l1', LectureStatus.ready),
        lecture('l2', LectureStatus.ready),
        lecture('busy', LectureStatus.processing),
      ],
    );
    notes = InMemoryNotesRepository([demoNote('l1')]);
    quiz = InMemoryQuizRepository(
      questions: [
        question('q1', topic: 'Heaps'),
        question('q2', correct: 'b', topic: 'Heaps'),
        question('q3', correct: 'c', topic: 'Sorting'),
      ],
    );
  });
  tearDown(() async {
    await courses.dispose();
    await notes.dispose();
  });

  Future<void> pumpAt(
    WidgetTester tester,
    String location, {
    QuizRepository? repository,
  }) async {
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          coursesRepositoryProvider.overrideWithValue(courses),
          notesRepositoryProvider.overrideWithValue(notes),
          quizRepositoryProvider.overrideWithValue(repository ?? quiz),
          quizRandomProvider.overrideWithValue(Random(7)),
          quizClockProvider.overrideWithValue(
            () => DateTime.utc(2026, 12, 5, 12),
          ),
        ],
        child: StudyApp(initialLocation: location),
      ),
    );
    await settle(tester);
  }

  QuizQuestion current(WidgetTester tester) =>
      tester.widget<QuestionView>(find.byType(QuestionView)).session.current;

  Future<void> answer(WidgetTester tester, {required bool correctly}) async {
    final q = current(tester);
    final id = correctly
        ? q.correctOptionId
        : q.options.firstWhere((o) => o.id != q.correctOptionId).id;
    await tester.tap(find.byKey(ValueKey('option-$id')));
    await settle(tester);
  }

  Future<void> tapNext(WidgetTester tester) async {
    final button = find.textContaining(RegExp('Next question|See results'));
    await tester.ensureVisible(button);
    await tester.tap(button);
    await settle(tester);
  }

  testWidgets('full lecture quiz: feedback, results, saved attempt', (
    tester,
  ) async {
    await pumpAt(tester, '/courses/c/lectures/l1/quiz');
    expect(find.text('Question 1 of 3'), findsOneWidget);
    expect(find.text('Next question'), findsNothing);

    await answer(tester, correctly: true);
    expect(find.text('Correct!'), findsOneWidget);
    expect(find.text('Explanation for ${current(tester).id}.'), findsOneWidget);
    expect(find.text('Slide 7'), findsOneWidget);
    await tapNext(tester);

    expect(find.text('Question 2 of 3'), findsOneWidget);
    final missed = current(tester);
    await answer(tester, correctly: false);
    final letter = String.fromCharCode(
      65 + missed.options.indexWhere((o) => o.id == missed.correctOptionId),
    );
    expect(find.text('Not quite. The answer is $letter.'), findsOneWidget);
    await tapNext(tester);

    await answer(tester, correctly: true);
    expect(find.text('See results'), findsOneWidget);
    await tapNext(tester);

    expect(find.text('67%'), findsOneWidget);
    expect(find.text('2 of 3 correct'), findsOneWidget);
    expect(find.text('Result saved'), findsOneWidget);
    expect(find.text('By topic'), findsOneWidget);
    expect(find.text('Review your mistakes'), findsOneWidget);
    expect(find.text(missed.question), findsOneWidget);

    final saved = quiz.attempts.single;
    expect(saved.lectureId, 'l1');
    expect(saved.courseId, 'c');
    expect(saved.score, closeTo(2 / 3, 1e-9));
    expect(saved.finishedAt, DateTime.utc(2026, 12, 5, 12));
    expect(saved.answers, hasLength(3));
  });

  testWidgets('weak topics update after the attempt is saved', (tester) async {
    await pumpAt(tester, '/courses/c/lectures/l1/quiz');
    for (var i = 0; i < 3; i++) {
      await answer(tester, correctly: false);
      await tapNext(tester);
    }
    expect(find.text('0%'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Heaps · 0%'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Sorting · 0%'), findsOneWidget);
  });

  testWidgets('keyboard: 1–4 answer, Enter continues', (tester) async {
    await pumpAt(tester, '/courses/c/lectures/l1/quiz');
    await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
    await settle(tester);
    expect(
      find.textContaining(RegExp(r'^(Correct!|Not quite)')),
      findsOneWidget,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(find.text('Question 2 of 3'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
    await settle(tester);
    expect(
      find.textContaining(RegExp(r'^(Correct!|Not quite)')),
      findsOneWidget,
    );
  });

  testWidgets('failed save can be retried', (tester) async {
    final flaky = FlakyQuizRepository(questions: [question('q1')]);
    addTearDown(flaky.dispose);
    await pumpAt(tester, '/courses/c/lectures/l1/quiz', repository: flaky);
    await answer(tester, correctly: true);
    await tapNext(tester);

    expect(find.text('Could not save your result'), findsOneWidget);
    expect(flaky.attempts, isEmpty);
    await tester.tap(find.text('Retry'));
    await settle(tester);
    expect(find.text('Result saved'), findsOneWidget);
    expect(flaky.attempts, hasLength(1));
  });

  testWidgets('try again starts a new round', (tester) async {
    await pumpAt(tester, '/courses/c/lectures/l1/quiz');
    for (var i = 0; i < 3; i++) {
      await answer(tester, correctly: true);
      await tapNext(tester);
    }
    expect(find.text('100%'), findsOneWidget);
    await tester.ensureVisible(find.text('Try again'));
    await tester.tap(find.text('Try again'));
    await settle(tester);
    expect(find.text('Question 1 of 3'), findsOneWidget);
  });

  testWidgets('course quiz uses every lecture, at most 10 questions', (
    tester,
  ) async {
    final many = InMemoryQuizRepository(
      questions: [
        for (var i = 0; i < 8; i++) question('a$i', lecture: 'l1'),
        for (var i = 0; i < 8; i++) question('b$i', lecture: 'l2'),
      ],
    );
    addTearDown(many.dispose);
    await pumpAt(tester, '/courses/c/quiz', repository: many);
    expect(find.text('Course quiz'), findsOneWidget);
    expect(find.text('Question 1 of 10'), findsOneWidget);
  });

  testWidgets('no questions or only malformed ones: empty state', (
    tester,
  ) async {
    final broken = InMemoryQuizRepository(
      questions: [question('bad', correct: 'z', lecture: 'l2')],
    );
    addTearDown(broken.dispose);
    await pumpAt(tester, '/courses/c/lectures/l2/quiz', repository: broken);
    expect(find.text('No quiz yet'), findsOneWidget);
  });

  testWidgets('error loading questions offers retry', (tester) async {
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          coursesRepositoryProvider.overrideWithValue(courses),
          quizQuestionsProvider((courseId: 'c', lectureId: 'l1'))
              .overrideWith((ref) => Stream.error(Exception('db'))),
        ],
        child: const StudyApp(initialLocation: '/courses/c/lectures/l1/quiz'),
      ),
    );
    await settle(tester);
    expect(find.text('Could not load the quiz'), findsOneWidget);
  });

  testWidgets('quiz button on notes opens the quiz; Done goes back', (
    tester,
  ) async {
    await pumpAt(tester, '/courses/c/lectures/l1');
    await tester.tap(find.widgetWithText(TextButton, 'Quiz'));
    await settle(tester);
    expect(find.text('Question 1 of 3'), findsOneWidget);

    for (var i = 0; i < 3; i++) {
      await answer(tester, correctly: true);
      await tapNext(tester);
    }
    await tester.ensureVisible(find.text('Done'));
    await tester.tap(find.text('Done'));
    await settle(tester);
    expect(find.text('Summary'), findsOneWidget);
  });

  testWidgets('quiz buttons only show when something is ready', (tester) async {
    await pumpAt(tester, '/courses/c/lectures/busy');
    expect(find.widgetWithText(TextButton, 'Quiz'), findsNothing);

    await pumpAt(tester, '/courses/c');
    // Fresh app for a new location.
  });

  testWidgets('course page shows the course quiz button', (tester) async {
    await pumpAt(tester, '/courses/c');
    await tester.tap(find.widgetWithText(TextButton, 'Course quiz'));
    await settle(tester);
    expect(find.text('Question 1 of 3'), findsOneWidget);
  });

  // Only in builds with --dart-define=CHAT=false (#134, #144).
  testWidgets('no Ask (chat) button on the course page', (tester) async {
    await pumpAt(tester, '/courses/c');
    expect(find.widgetWithText(TextButton, 'Course quiz'), findsOneWidget);
    expect(
      find.widgetWithText(TextButton, 'Ask about this course'),
      findsNothing,
    );
  }, skip: chatEnabled);

  testWidgets('no Ask (chat) button on a ready lecture', (tester) async {
    await pumpAt(tester, '/courses/c/lectures/l1');
    expect(find.widgetWithText(TextButton, 'Quiz'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Ask'), findsNothing);
  }, skip: chatEnabled);
}
