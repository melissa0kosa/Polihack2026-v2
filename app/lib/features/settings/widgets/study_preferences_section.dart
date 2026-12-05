import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/db/study_preferences_repository.dart';
import '../../study_plan/data/plan_format.dart';

/// How the study plan is made (#255, contracts §2.15): study block and break
/// length, rest days, order, mix, adapting to activity and AI suggestions.
/// Synced to every device; plans are regenerated with them.
class StudyPreferencesSection extends ConsumerWidget {
  const StudyPreferencesSection({super.key});

  Future<void> _save(
    BuildContext context,
    WidgetRef ref,
    StudyPreferences prefs,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(studyPreferencesRepositoryProvider).save(prefs);
    } catch (_) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Could not save. Try again.')),
        );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return switch (ref.watch(studyPreferencesProvider)) {
      AsyncData(value: final p) => _Controls(
        prefs: p,
        onChanged: (next) => _save(context, ref, next),
      ),
      AsyncError() => const ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(Icons.error_outline),
        title: Text('Study settings could not be read.'),
      ),
      _ => const SizedBox.shrink(),
    };
  }
}

class _Controls extends StatelessWidget {
  const _Controls({required this.prefs, required this.onChanged});

  final StudyPreferences prefs;
  final ValueChanged<StudyPreferences> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = prefs;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Line(
          label: 'Study block',
          control: _Stepper(
            value: p.sessionMinutes,
            min: StudyPreferences.minSessionMinutes,
            max: StudyPreferences.maxSessionMinutes,
            what: 'study block',
            onChanged: (v) => onChanged(p.copyWith(sessionMinutes: v)),
          ),
        ),
        _Line(
          label: 'Break between blocks',
          control: _Stepper(
            value: p.breakMinutes,
            min: 0,
            max: StudyPreferences.maxBreakMinutes,
            what: 'break',
            onChanged: (v) => onChanged(p.copyWith(breakMinutes: v)),
          ),
        ),
        const SizedBox(height: 8),
        Text('Rest days', style: theme.textTheme.titleSmall),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (var d = DateTime.monday; d <= DateTime.sunday; d++)
              FilterChip(
                label: Text(weekdayName(d)),
                selected: p.isRestDay(d),
                onSelected: (on) => onChanged(
                  p.copyWith(
                    restDays: on
                        ? {...p.restDays, d}
                        : ({...p.restDays}..remove(d)),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        _Line(
          label: 'Order',
          control: SegmentedButton<TaskOrder>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(
                value: TaskOrder.courseOrder,
                label: Text('Course order'),
              ),
              ButtonSegment(
                value: TaskOrder.hardestFirst,
                label: Text('Hardest first'),
              ),
            ],
            selected: {p.taskOrder},
            onSelectionChanged: (s) =>
                onChanged(p.copyWith(taskOrder: s.single)),
          ),
        ),
        _Line(
          label: 'Mix',
          control: SegmentedButton<StudyMix>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: StudyMix.balanced, label: Text('Balanced')),
              ButtonSegment(
                value: StudyMix.moreCards,
                label: Text('More cards'),
              ),
              ButtonSegment(
                value: StudyMix.moreQuizzes,
                label: Text('More quizzes'),
              ),
            ],
            selected: {p.mix},
            onSelectionChanged: (s) => onChanged(p.copyWith(mix: s.single)),
          ),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          secondary: const Icon(Icons.insights_outlined),
          title: const Text('Adapt to how I study'),
          subtitle: const Text('Uses your pace and quiz results.'),
          value: p.adaptToActivity,
          onChanged: (on) => onChanged(p.copyWith(adaptToActivity: on)),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          secondary: const Icon(Icons.auto_awesome_outlined),
          title: const Text('AI suggestions'),
          subtitle: const Text(
            'Sends a study summary to the AI. Never your files.',
          ),
          value: p.aiAdvice,
          onChanged: (on) => onChanged(p.copyWith(aiAdvice: on)),
        ),
      ],
    );
  }
}

/// A label with its control; the control wraps below on narrow windows.
class _Line extends StatelessWidget {
  const _Line({required this.label, required this.control});

  final String label;
  final Widget control;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 16,
      runSpacing: 8,
      children: [
        Text(label, style: Theme.of(context).textTheme.titleSmall),
        control,
      ],
    ),
  );
}

/// Minutes with − and + buttons, in steps of 5.
class _Stepper extends StatelessWidget {
  const _Stepper({
    required this.value,
    required this.min,
    required this.max,
    required this.what,
    required this.onChanged,
  });

  static const _step = 5;

  final int value;
  final int min;
  final int max;

  /// For the buttons' tooltips, e.g. "Shorter study block".
  final String what;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      IconButton.outlined(
        tooltip: 'Shorter $what',
        onPressed: value - _step < min ? null : () => onChanged(value - _step),
        icon: const Icon(Icons.remove),
      ),
      SizedBox(
        width: 96,
        child: Text(
          value == 0 ? 'None' : formatMinutes(value),
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleSmall,
        ),
      ),
      IconButton.outlined(
        tooltip: 'Longer $what',
        onPressed: value + _step > max ? null : () => onChanged(value + _step),
        icon: const Icon(Icons.add),
      ),
    ],
  );
}
