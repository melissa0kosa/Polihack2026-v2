import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/models/quiz.dart';
import '../../notes/widgets/citation_chips.dart';
import '../data/quiz_session.dart';
import '../../shell/info_tag.dart';
import 'answer_bulb.dart';

/// One question: options, then feedback with the explanation and source.
/// Keys 1–4 or A–D pick an option, Enter goes on.
class QuestionView extends StatelessWidget {
  const QuestionView({
    super.key,
    required this.session,
    required this.onAnswer,
    required this.onNext,
  });

  final QuizSession session;
  final ValueChanged<String> onAnswer;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final question = session.current;
    final answer = session.currentAnswer;

    void pick(int i) {
      if (answer == null && i < question.options.length) {
        onAnswer(question.options[i].id);
      }
    }

    void next() {
      if (answer != null) onNext();
    }

    return CallbackShortcuts(
      bindings: {
        for (var i = 0; i < 4; i++) ...{
          SingleActivator(
            LogicalKeyboardKey(LogicalKeyboardKey.digit1.keyId + i),
          ): () =>
              pick(i),
          SingleActivator(
            LogicalKeyboardKey(LogicalKeyboardKey.keyA.keyId + i),
          ): () =>
              pick(i),
        },
        const SingleActivator(LogicalKeyboardKey.enter): next,
        const SingleActivator(LogicalKeyboardKey.numpadEnter): next,
      },
      child: Focus(
        autofocus: true,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              padding: const EdgeInsets.all(24),
              children: [
                Text(
                  'Question ${session.index + 1} of ${session.length}',
                  style: theme.textTheme.labelLarge,
                ),
                const SizedBox(height: 8),
                LinearProgressIndicator(
                  value:
                      (session.index + (answer == null ? 0 : 1)) /
                      session.length,
                ),
                const SizedBox(height: 20),
                Wrap(
                  spacing: 8,
                  children: [
                    if (question.topic.isNotEmpty) InfoTag(question.topic),
                    InfoTag(_difficultyLabel(question.difficulty)),
                  ],
                ),
                const SizedBox(height: 12),
                Text(question.question, style: theme.textTheme.titleLarge),
                const SizedBox(height: 20),
                for (var i = 0; i < question.options.length; i++)
                  _OptionTile(
                    letter: String.fromCharCode(65 + i),
                    option: question.options[i],
                    state: _optionState(question, question.options[i], answer),
                    onTap: answer == null ? () => pick(i) : null,
                  ),
                if (answer != null) ...[
                  const SizedBox(height: 8),
                  _Feedback(question: question, answer: answer),
                  const SizedBox(height: 20),
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: FilledButton.icon(
                      onPressed: onNext,
                      icon: Icon(
                        session.isLast ? Icons.flag : Icons.arrow_forward,
                      ),
                      label: Text(
                        session.isLast ? 'See results' : 'Next question',
                      ),
                    ),
                  ),
                ] else
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      'Tip: press 1–4 or A–D to answer, Enter to continue.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.outline,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String _difficultyLabel(QuizDifficulty d) => switch (d) {
  QuizDifficulty.easy => 'Easy',
  QuizDifficulty.medium => 'Medium',
  QuizDifficulty.hard => 'Hard',
};

enum _OptionState { idle, correct, wrongChoice, dimmed }

_OptionState _optionState(
  QuizQuestion question,
  QuizOption option,
  QuizAnswer? answer,
) {
  if (answer == null) return _OptionState.idle;
  if (option.id == question.correctOptionId) return _OptionState.correct;
  if (option.id == answer.chosenOptionId) return _OptionState.wrongChoice;
  return _OptionState.dimmed;
}

class _OptionTile extends StatelessWidget {
  const _OptionTile({
    required this.letter,
    required this.option,
    required this.state,
    required this.onTap,
  });

  final String letter;
  final QuizOption option;
  final _OptionState state;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (
      Color? background,
      Color? foreground,
      IconData? icon,
    ) = switch (state) {
      _OptionState.correct => (
        scheme.primaryContainer,
        scheme.onPrimaryContainer,
        Icons.check_circle,
      ),
      _OptionState.wrongChoice => (
        scheme.errorContainer,
        scheme.onErrorContainer,
        Icons.cancel,
      ),
      _OptionState.dimmed => (null, scheme.outline, null),
      _OptionState.idle => (null, null, null),
    };

    return Card(
      key: ValueKey('option-${option.id}'),
      margin: const EdgeInsets.only(bottom: 10),
      color: background,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              CircleAvatar(
                radius: 14,
                backgroundColor: scheme.secondaryContainer,
                foregroundColor: scheme.onSecondaryContainer,
                child: Text(letter, style: const TextStyle(fontSize: 13)),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  option.text,
                  style: Theme.of(context).textTheme.bodyLarge
                      ?.copyWith(color: foreground),
                ),
              ),
              if (icon != null) ...[
                const SizedBox(width: 8),
                Icon(icon, color: foreground),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Feedback extends StatelessWidget {
  const _Feedback({required this.question, required this.answer});

  final QuizQuestion question;
  final QuizAnswer answer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final index = question.options.indexWhere(
      (o) => o.id == question.correctOptionId,
    );
    final letter = String.fromCharCode(65 + index);
    return Card(
      color: theme.colorScheme.surfaceContainerHigh,
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AnswerBulb(
              key: ValueKey('bulb-${question.id}'),
              lit: answer.correct,
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    answer.correct
                        ? 'Correct!'
                        : 'Not quite. The answer is $letter.',
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: answer.correct
                          ? theme.colorScheme.primary
                          : theme.colorScheme.error,
                    ),
                  ),
                  if (question.explanation.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      question.explanation,
                      style: theme.textTheme.bodyLarge?.copyWith(height: 1.5),
                    ),
                  ],
                  if (question.citations.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text('Source', style: theme.textTheme.labelMedium),
                    const SizedBox(height: 4),
                    CitationChips(citations: question.citations),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
