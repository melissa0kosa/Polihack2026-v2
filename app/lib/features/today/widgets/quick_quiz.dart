import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme.dart';
import '../../../core/models/quiz.dart';
import '../../shell/study_pattern.dart';
import '../data/today_session.dart';
import 'section_card.dart';
import '../../quiz/widgets/answer_bulb.dart';

/// A concise quiz: one question at a time, instant feedback, a score.
class QuickQuiz extends ConsumerStatefulWidget {
  const QuickQuiz({super.key, required this.questions});

  final List<QuizQuestion> questions;

  @override
  ConsumerState<QuickQuiz> createState() => _QuickQuizState();
}

class _QuickQuizState extends ConsumerState<QuickQuiz> {
  int _index = 0;
  int _correct = 0;
  String? _chosen;

  void _choose(QuizQuestion q, String optionId) {
    if (_chosen != null) return;
    setState(() {
      _chosen = optionId;
      if (optionId == q.correctOptionId) _correct++;
    });
  }

  void _next() {
    setState(() {
      _index++;
      _chosen = null;
    });
    if (_index >= widget.questions.length) {
      ref
          .read(todaySessionProvider.notifier)
          .finishQuiz(_correct, widget.questions.length);
    }
  }

  void _restart() => setState(() {
    _index = 0;
    _correct = 0;
    _chosen = null;
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = AppPalette.of(context);
    final total = widget.questions.length;
    final done = _index >= total;

    return SectionCard(
      icon: Icons.quiz_outlined,
      title: 'Quick quiz',
      subtitle: '$total questions · instant feedback',
      trailing: SoftTag(done ? 'Done' : '${_index + 1} / $total'),
      children: [
        if (done)
          PatternedSurface(
            pattern: StudyPattern.dots,
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                children: [
                  Text(
                    '$_correct / $total',
                    style: theme.textTheme.displaySmall,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _correct == total
                        ? 'Perfect. This lecture sticks.'
                        : 'Review the ones you missed in the notes.',
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 16),
                  OutlinedButton(
                    onPressed: _restart,
                    child: const Text('Try again'),
                  ),
                ],
              ),
            ),
          )
        else ...[
          _question(context, widget.questions[_index], p),
        ],
      ],
    );
  }

  Widget _question(BuildContext context, QuizQuestion q, AppPalette p) {
    final theme = Theme.of(context);
    final answered = _chosen != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(_plain(q.question), style: theme.textTheme.titleMedium),
        const SizedBox(height: 14),
        for (final o in q.options)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _OptionTile(
              text: _plain(o.text),
              letter: o.id.toUpperCase(),
              state: !answered
                  ? _OptionState.idle
                  : o.id == q.correctOptionId
                  ? _OptionState.correct
                  : o.id == _chosen
                  ? _OptionState.wrong
                  : _OptionState.dimmed,
              onTap: () => _choose(q, o.id),
            ),
          ),
        if (answered) ...[
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AnswerBulb(
                  key: ValueKey('bulb-$_index'),
                  lit: _chosen == q.correctOptionId,
                  height: 100,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    '${_chosen == q.correctOptionId ? 'Correct. ' : 'Not quite. '}'
                    '${_plain(q.explanation)}',
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton(
              onPressed: _next,
              child: Text(
                _index + 1 == widget.questions.length ? 'See score' : 'Next',
              ),
            ),
          ),
        ],
      ],
    );
  }
}

enum _OptionState { idle, correct, wrong, dimmed }

class _OptionTile extends StatelessWidget {
  const _OptionTile({
    required this.text,
    required this.letter,
    required this.state,
    required this.onTap,
  });

  final String text;
  final String letter;
  final _OptionState state;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = AppPalette.of(context);
    final error = theme.colorScheme.error;
    final (border, width, icon) = switch (state) {
      _OptionState.correct => (p.accent, 2.0, Icons.check_circle),
      _OptionState.wrong => (error, 2.0, Icons.cancel_outlined),
      _ => (p.border, 1.0, null),
    };
    return Opacity(
      opacity: state == _OptionState.dimmed ? 0.55 : 1,
      child: Material(
        color: state == _OptionState.correct ? p.accentSoft : p.background,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: border, width: width),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: state == _OptionState.idle ? onTap : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Text(
                  letter,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: p.muted,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(child: Text(text, style: theme.textTheme.bodyMedium)),
                if (icon != null)
                  Icon(
                    icon,
                    size: 20,
                    color: state == _OptionState.wrong ? error : p.accent,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String _plain(String s) => s.replaceAll('**', '').replaceAll('`', '');
