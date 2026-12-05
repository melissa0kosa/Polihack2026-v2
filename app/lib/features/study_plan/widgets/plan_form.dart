import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/db/study_plan_repository.dart';
import '../../../core/planner/planner.dart';
import '../data/plan_format.dart';
import '../data/study_plan_providers.dart';
import 'goal_picker.dart';

/// The goal (#79), its date (the exam, or an optional "by" date) and study
/// hours (the same every day, or per weekday). Saving (re)generates the plan.
class PlanForm extends ConsumerStatefulWidget {
  const PlanForm({
    super.key,
    required this.courseId,
    this.initial,
    this.onCancel,
    this.onSaved,
    this.initialGoal = PlanGoal.exam,
  });

  final String courseId;

  /// The current plan when editing.
  final StudyPlanView? initial;
  final VoidCallback? onCancel;
  final VoidCallback? onSaved;

  /// The goal selected first when there is no [initial] plan.
  final PlanGoal initialGoal;

  @override
  ConsumerState<PlanForm> createState() => _PlanFormState();
}

class _PlanFormState extends ConsumerState<PlanForm> {
  static const _defaultHours = 2.0;

  late PlanGoal _goal;

  /// The exam date, or the target date of catch up / revise.
  CalendarDate? _date;
  late bool _sameEveryDay;
  late List<double> _hours; // Monday first
  bool _saving = false;
  bool _submitted = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    final today = planToday(ref);
    _goal = initial?.goal ?? widget.initialGoal;
    final date = initial == null ? null : planDeadline(initial);
    _date = date != null && date.compareTo(today) > 0 ? date : null;
    _hours = [
      for (var d = 1; d <= 7; d++)
        initial?.hoursPerDay.forWeekday(d) ?? _defaultHours,
    ];
    _sameEveryDay = _hours.every((h) => h == _hours.first);
  }

  WeeklyHours get _weekly => WeeklyHours(
    mon: _hours[0],
    tue: _hours[1],
    wed: _hours[2],
    thu: _hours[3],
    fri: _hours[4],
    sat: _hours[5],
    sun: _hours[6],
  );

  bool get _hasDate => _goal != PlanGoal.keepUp;

  String? get _dateError {
    if (!_hasDate) return null;
    final date = _date;
    if (date == null) {
      return _goal == PlanGoal.exam ? 'Pick the exam date.' : null;
    }
    if (date.compareTo(planToday(ref)) <= 0) {
      return _goal == PlanGoal.exam
          ? 'The exam must be after today.'
          : 'Pick a day after today.';
    }
    return null;
  }

  String get _dateTitle => switch (_goal) {
    PlanGoal.exam => 'Exam date',
    PlanGoal.catchUp => 'Caught up by (optional)',
    PlanGoal.revise => 'Revised by (optional)',
    PlanGoal.keepUp => '',
  };

  Future<void> _pickDate() async {
    final today = planToday(ref);
    final first = today.addDays(1);
    final current = _date ?? today.addDays(14);
    final initial = current.compareTo(first) < 0 ? first : current;
    DateTime asDate(CalendarDate d) => DateTime(d.year, d.month, d.day);
    final picked = await showDatePicker(
      context: context,
      helpText: _goal == PlanGoal.exam ? 'Exam date' : 'Target date',
      initialDate: asDate(initial),
      firstDate: asDate(first),
      lastDate: asDate(today.addDays(365)),
    );
    if (picked != null && mounted) {
      setState(() => _date = CalendarDate.of(picked));
    }
  }

  void _setHours(int index, double value) => setState(() {
    if (_sameEveryDay) {
      _hours = List.filled(7, value);
    } else {
      _hours[index] = value;
    }
  });

  Future<void> _save() async {
    setState(() {
      _submitted = true;
      _error = null;
    });
    if (_dateError != null || _weekly.validate() != null) return;
    setState(() => _saving = true);
    try {
      await ref
          .read(studyPlanRepositoryProvider)
          .savePlan(
            courseId: widget.courseId,
            goal: _goal,
            examDate: _goal == PlanGoal.exam ? _date : null,
            targetDate: _hasDate && _goal != PlanGoal.exam ? _date : null,
            hoursPerDay: _weekly,
          );
      widget.onSaved?.call();
    } on ArgumentError catch (e) {
      _error = '${e.message}';
    } catch (_) {
      _error = 'Could not save the plan. Try again.';
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final today = planToday(ref);
    final date = _date;
    final dateError = _submitted ? _dateError : null;
    final hoursError = _weekly.validate();
    final error = _error;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Goal', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        GoalPicker(
          value: _goal,
          enabled: !_saving,
          onChanged: (goal) => setState(() {
            _goal = goal;
            _submitted = false;
            _error = null;
          }),
        ),
        const SizedBox(height: 20),
        if (_hasDate) ...[
          Text(_dateTitle, style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton.icon(
                onPressed: _saving ? null : _pickDate,
                icon: const Icon(Icons.event),
                label: Text(
                  date == null
                      ? _goal == PlanGoal.exam
                            ? 'Choose exam date'
                            : 'Choose a date'
                      : '${formatDate(date, thisYear: today.year)} · in '
                            '${today.daysUntil(date)} days',
                ),
              ),
              if (date != null && _goal != PlanGoal.exam)
                IconButton(
                  tooltip: 'No date',
                  onPressed: _saving
                      ? null
                      : () => setState(() => _date = null),
                  icon: const Icon(Icons.clear),
                ),
            ],
          ),
        ],
        if (dateError != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              dateError,
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        if (_hasDate) const SizedBox(height: 20),
        Text('Study time per day', style: theme.textTheme.titleMedium),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Same every day'),
          value: _sameEveryDay,
          onChanged: _saving
              ? null
              : (same) => setState(() {
                  _sameEveryDay = same;
                  if (same) _hours = List.filled(7, _hours.first);
                }),
        ),
        if (_sameEveryDay)
          _HoursStepper(
            label: 'Every day',
            value: _hours.first,
            enabled: !_saving,
            onChanged: (v) => _setHours(0, v),
          )
        else
          for (var i = 0; i < 7; i++)
            _HoursStepper(
              label: weekdayName(i + 1),
              value: _hours[i],
              enabled: !_saving,
              onChanged: (v) => _setHours(i, v),
            ),
        if (hoursError != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              hoursError,
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              error,
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        const SizedBox(height: 20),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: _saving || hoursError != null ? null : _save,
              icon: _saving
                  ? const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.auto_awesome),
              label: Text(
                widget.initial == null ? 'Create plan' : 'Update plan',
              ),
            ),
            if (widget.onCancel != null)
              TextButton(
                onPressed: _saving ? null : widget.onCancel,
                child: const Text('Cancel'),
              ),
          ],
        ),
      ],
    );
  }
}

/// − 2.5 h + in steps of 0.5, between 0 and 16.
class _HoursStepper extends StatelessWidget {
  const _HoursStepper({
    required this.label,
    required this.value,
    required this.onChanged,
    required this.enabled,
  });

  final String label;
  final double value;
  final ValueChanged<double> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      SizedBox(width: 88, child: Text(label)),
      IconButton(
        tooltip: 'Less time on $label',
        icon: const Icon(Icons.remove_circle_outline),
        onPressed: enabled && value > 0 ? () => onChanged(value - 0.5) : null,
      ),
      SizedBox(
        width: 64,
        child: Text(
          value == 0 ? 'Off' : formatHours(value),
          textAlign: TextAlign.center,
        ),
      ),
      IconButton(
        tooltip: 'More time on $label',
        icon: const Icon(Icons.add_circle_outline),
        onPressed: enabled && value < 16 ? () => onChanged(value + 0.5) : null,
      ),
    ],
  );
}
