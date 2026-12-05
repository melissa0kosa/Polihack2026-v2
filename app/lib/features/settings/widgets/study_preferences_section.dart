import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/db/study_preferences_repository.dart';
import '../../../core/planner/planner.dart';
import '../../study_plan/data/study_plan_providers.dart';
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
        today: planToday(ref),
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
  const _Controls({
    required this.prefs,
    required this.today,
    required this.onChanged,
  });

  final StudyPreferences prefs;
  final CalendarDate today;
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
        const SizedBox(height: 16),
        _Breaks(
          dates: p.breakDates,
          today: today,
          onChanged: (dates) => onChanged(p.copyWith(breakDates: dates)),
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

/// Days off such as holidays (contracts §2.15): nothing is planned on them.
/// Shown as ranges from today on; past dates are dropped on save.
class _Breaks extends StatelessWidget {
  const _Breaks({
    required this.dates,
    required this.today,
    required this.onChanged,
  });

  final Set<CalendarDate> dates;
  final CalendarDate today;
  final ValueChanged<Set<CalendarDate>> onChanged;

  /// Consecutive dates from today on, as (first, last) ranges.
  List<(CalendarDate, CalendarDate)> get _ranges {
    final days = [
      for (final d in dates)
        if (d.compareTo(today) >= 0) d,
    ]..sort();
    final out = <(CalendarDate, CalendarDate)>[];
    for (final d in days) {
      if (out.isNotEmpty && out.last.$2.addDays(1) == d) {
        out.last = (out.last.$1, d);
      } else {
        out.add((d, d));
      }
    }
    return out;
  }

  String _label((CalendarDate, CalendarDate) r) {
    final (a, b) = r;
    final from = formatDate(a, thisYear: today.year);
    return a == b ? from : '$from – ${formatDate(b, thisYear: today.year)}';
  }

  Future<void> _add(BuildContext context) async {
    final start = DateTime(today.year, today.month, today.day);
    final picked = await showDateRangePicker(
      context: context,
      firstDate: start,
      lastDate: start.add(const Duration(days: 366)),
      helpText: 'Pick your break',
      saveText: 'Add',
    );
    if (picked == null) return;
    final first = CalendarDate.of(picked.start);
    final days = first.daysUntil(CalendarDate.of(picked.end));
    onChanged({...dates, for (var i = 0; i <= days; i++) first.addDays(i)});
  }

  @override
  Widget build(BuildContext context) {
    final ranges = _ranges;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Breaks', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final r in ranges)
              InputChip(
                label: Text(_label(r)),
                deleteButtonTooltipMessage: 'Remove break ${_label(r)}',
                onDeleted: () {
                  final (a, b) = r;
                  onChanged({
                    for (final d in dates)
                      if (d.compareTo(a) < 0 || d.compareTo(b) > 0) d,
                  });
                },
              ),
            ActionChip(
              avatar: const Icon(Icons.add),
              label: const Text('Add break'),
              onPressed: () => _add(context),
            ),
          ],
        ),
      ],
    );
  }
}
