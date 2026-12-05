import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/db/task_time_tracker.dart';
import '../study_plan/widgets/study_time_scope.dart';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/quiz.dart';
import '../courses/widgets/state_views.dart';
import 'data/quiz_providers.dart';
import 'data/quiz_session.dart';
import 'widgets/question_view.dart';
import 'widgets/quiz_results_view.dart';

/// Multiple-choice quiz for one lecture, or for a whole course when
/// [lectureId] is null. The finished attempt is saved for weak topics and
/// the study plan.
class QuizScreen extends ConsumerStatefulWidget {
  const QuizScreen({super.key, required this.courseId, this.lectureId});

  final String courseId;
  final String? lectureId;

  @override
  ConsumerState<QuizScreen> createState() => _QuizScreenState();
}

class _QuizScreenState extends ConsumerState<QuizScreen> {
  QuizSession? _session;
  final _stopwatch = Stopwatch();
  QuizAttempt? _attempt;
  SaveStatus _saveStatus = SaveStatus.saving;

  QuizScope get _scope =>
      (courseId: widget.courseId, lectureId: widget.lectureId);

  /// Questions are picked once per round, so later data updates do not
  /// reshuffle a quiz in progress.
  QuizSession? _sessionFor(List<QuizQuestion> questions) {
    if (_session == null) {
      final picked = pickQuizQuestions(questions, ref.read(quizRandomProvider));
      if (picked.isEmpty) return null;
      _session = QuizSession(picked, startedAt: ref.read(quizClockProvider)());
      _stopwatch
        ..reset()
        ..start();
    }
    return _session;
  }

  void _answer(String optionId) {
    setState(
      () => _session!.answer(optionId, timeMs: _stopwatch.elapsedMilliseconds),
    );
    _stopwatch.stop();
  }

  void _next() {
    final session = _session!;
    if (session.isLast) {
      _finish(session);
      return;
    }
    setState(session.next);
    _stopwatch
      ..reset()
      ..start();
  }

  void _finish(QuizSession session) {
    final attempt = session.toAttempt(
      id: newUuid(ref.read(quizRandomProvider)),
      courseId: widget.courseId,
      lectureId: widget.lectureId,
      finishedAt: ref.read(quizClockProvider)(),
    );
    setState(() => _attempt = attempt);
    _save();
  }

  Future<void> _save() async {
    final attempt = _attempt;
    if (attempt == null) return;
    setState(() => _saveStatus = SaveStatus.saving);
    try {
      await ref.read(quizRepositoryProvider).saveAttempt(attempt);
      if (mounted) setState(() => _saveStatus = SaveStatus.saved);
    } catch (_) {
      if (mounted) setState(() => _saveStatus = SaveStatus.failed);
    }
  }

  void _tryAgain() => setState(() {
    _session = null;
    _attempt = null;
  });

  void _done() {
    if (context.canPop()) {
      context.pop();
      return;
    }
    final course = '/courses/${Uri.encodeComponent(widget.courseId)}';
    final lectureId = widget.lectureId;
    context.go(
      lectureId == null
          ? course
          : '$course/lectures/${Uri.encodeComponent(lectureId)}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final questions = ref.watch(quizQuestionsProvider(_scope));
    final isCourseQuiz = widget.lectureId == null;

    final Widget body;
    final attempt = _attempt;
    if (attempt != null && _session != null) {
      body = QuizResultsView(
        attempt: attempt,
        questions: _session!.questions,
        saveStatus: _saveStatus,
        onRetrySave: _save,
        onTryAgain: _tryAgain,
        onDone: _done,
      );
    } else {
      body = switch (questions) {
        AsyncData(value: final list) => switch (_sessionFor(list)) {
          final session? => StudyTimeScope(
            activity: StudyActivity.quiz,
            courseId: widget.courseId,
            lectureId: widget.lectureId,
            child: QuestionView(
              key: ValueKey('q-${session.index}'),
              session: session,
              onAnswer: _answer,
              onNext: _next,
            ),
          ),
          null => MessageView(
            icon: Icons.quiz_outlined,
            title: 'No quiz yet',
            message: isCourseQuiz
                ? 'Questions appear here once lectures in this course are '
                      'processed.'
                : 'Questions are generated together with the notes and '
                      'appear once the lecture is processed.',
            actionLabel: 'Back',
            onAction: _done,
          ),
        },
        AsyncError() => ErrorView(
          what: 'the quiz',
          onRetry: () => ref.invalidate(quizQuestionsProvider(_scope)),
        ),
        _ => const LoadingView(),
      };
    }

    return Scaffold(
      appBar: AppBar(title: Text(isCourseQuiz ? 'Course quiz' : 'Quiz')),
      body: body,
    );
  }
}
