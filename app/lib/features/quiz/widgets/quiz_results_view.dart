import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/models/quiz.dart';
import '../../notes/widgets/citation_chips.dart';
import '../data/quiz_providers.dart';

enum SaveStatus { saving, saved, failed }

/// Score, results per topic, the course's weak topics and a review of the
/// mistakes.
class QuizResultsView extends ConsumerWidget {
  const QuizResultsView({
    super.key,
    required this.attempt,
    required this.questions,
    required this.saveStatus,
    required this.onRetrySave,
    required this.onTryAgain,
    required this.onDone,
  });

  final QuizAttempt attempt;
  final List<QuizQuestion> questions;
  final SaveStatus saveStatus;
  final VoidCallback onRetrySave;
  final VoidCallback onTryAgain;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final byId = {for (final q in questions) q.id: q};
    final results = topicResults(attempt, {
      for (final q in questions) q.id: q.topic,
    });
    final correct = attempt.answers.where((a) => a.correct).length;
    final percent = (attempt.score * 100).round();
    final mistakes = [
      for (final a in attempt.answers)
        if (!a.correct && byId[a.questionId] != null) (a, byId[a.questionId]!),
    ];
    final weak = ref.watch(weakTopicsProvider(attempt.courseId));

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Center(
              child: Text(
                '$percent%',
                style: theme.textTheme.displayMedium?.copyWith(
                  color: theme.colorScheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Center(
              child: Text(
                '$correct of ${attempt.answers.length} correct',
                style: theme.textTheme.titleMedium,
              ),
            ),
            const SizedBox(height: 4),
            Center(child: Text(_encouragement(attempt.score))),
            const SizedBox(height: 12),
            Center(
              child: _SaveLine(status: saveStatus, onRetry: onRetrySave),
            ),
            const SizedBox(height: 24),
            Text('By topic', style: theme.textTheme.titleLarge),
            const SizedBox(height: 8),
            for (final r in results) _TopicRow(result: r),
            const SizedBox(height: 24),
            Text(
              'Weak topics in this course',
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: 4),
            Text(
              'Below 60% over your last 3 quizzes. Your study plan gives '
              'these extra review time.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            switch (weak) {
              AsyncData(value: final list) when list.isEmpty => const Text(
                'None right now. Nice work!',
              ),
              AsyncData(value: final list) => Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final w in list)
                    Chip(
                      avatar: Icon(
                        Icons.trending_down,
                        size: 18,
                        color: theme.colorScheme.error,
                      ),
                      label: Text(
                        '${w.topic} · ${(w.accuracy * 100).round()}%',
                      ),
                    ),
                ],
              ),
              AsyncError() => const Text('Could not load weak topics.'),
              _ => const LinearProgressIndicator(),
            },
            if (mistakes.isNotEmpty) ...[
              const SizedBox(height: 24),
              Text('Review your mistakes', style: theme.textTheme.titleLarge),
              const SizedBox(height: 8),
              for (final (answer, question) in mistakes)
                _MistakeCard(question: question, answer: answer),
            ],
            const SizedBox(height: 24),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 12,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: onTryAgain,
                  icon: const Icon(Icons.replay),
                  label: const Text('Try again'),
                ),
                FilledButton(onPressed: onDone, child: const Text('Done')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

String _encouragement(double score) => switch (score) {
  >= 0.9 => 'Excellent!',
  >= 0.7 => 'Good job.',
  >= 0.5 => 'Getting there. Review the mistakes below.',
  _ => 'Worth another look at the notes.',
};

class _SaveLine extends StatelessWidget {
  const _SaveLine({required this.status, required this.onRetry});

  final SaveStatus status;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return switch (status) {
      SaveStatus.saving => Text('Saving…', style: theme.textTheme.bodySmall),
      SaveStatus.saved => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.check, size: 16, color: theme.colorScheme.primary),
          const SizedBox(width: 4),
          Text('Result saved', style: theme.textTheme.bodySmall),
        ],
      ),
      SaveStatus.failed => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.error_outline, size: 16, color: theme.colorScheme.error),
          const SizedBox(width: 4),
          Text(
            'Could not save your result',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.error,
            ),
          ),
          TextButton(onPressed: onRetry, child: const Text('Retry')),
        ],
      ),
    };
  }
}

class _TopicRow extends StatelessWidget {
  const _TopicRow({required this.result});

  final TopicResult result;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = result.isWeak
        ? theme.colorScheme.error
        : theme.colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(flex: 3, child: Text(result.topic)),
          Expanded(
            flex: 2,
            child: LinearProgressIndicator(
              value: result.accuracy,
              color: color,
              minHeight: 6,
              borderRadius: BorderRadius.circular(3),
            ),
          ),
          SizedBox(
            width: 56,
            child: Text(
              '${result.correct}/${result.total}',
              textAlign: TextAlign.end,
            ),
          ),
        ],
      ),
    );
  }
}

class _MistakeCard extends StatelessWidget {
  const _MistakeCard({required this.question, required this.answer});

  final QuizQuestion question;
  final QuizAnswer answer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    String optionText(String id) =>
        question.options.where((o) => o.id == id).firstOrNull?.text ?? '?';
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(question.question, style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(
              'Your answer: ${optionText(answer.chosenOptionId)}',
              style: TextStyle(color: theme.colorScheme.error),
            ),
            Text(
              'Correct: ${optionText(question.correctOptionId)}',
              style: TextStyle(color: theme.colorScheme.primary),
            ),
            if (question.explanation.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(question.explanation),
            ],
            const SizedBox(height: 8),
            CitationChips(citations: question.citations),
          ],
        ),
      ),
    );
  }
}
