import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/db/study_plan_repository.dart';
import '../../../core/planner/planner.dart';
import '../data/plan_format.dart';
import '../data/study_plan_providers.dart';

/// Exam date and study hours (the same every day, or per weekday). Saving
/// (re)generates the plan.
class PlanForm extends ConsumerStatefulWidget {
  const PlanForm({
    super.key,
    required this.courseId,
    this.initial,
    this.onCancel,
    this.onSaved,
  });

  final String courseId;

  /// The current plan when editing.
  final StudyPlanView? initial;
  final VoidCallback? onCancel;
  final VoidCallback? onSaved;

  @override
  ConsumerState<PlanForm> createState() => _PlanFormState();
}

class _PlanFormState extends ConsumerState<PlanForm> {
  static const _defaultHours = 2.0;

  CalendarDate? _examDate;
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
    _examDate = initial != null && initial.examDate.compareTo(today) > 0
        ? initial.examDate
        : null;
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

  String? get _dateError {
    final date = _examDate;
    if (date == null) return 'Pick the exam date.';
    if (date.compareTo(planToday(ref)) <= 0) {
      return 'The exam must be after today.';
    }
    return null;
  }

  Future<void> _pickDate() async {
    final today = planToday(ref);
    final first = today.addDays(1);
    final current = _examDate ?? today.addDays(14);
    final initial = current.compareTo(first) < 0 ? first : current;
    DateTime asDate(CalendarDate d) => DateTime(d.year, d.month, d.day);
    final picked = await showDatePicker(
      context: context,
      helpText: 'Exam date',
      initialDate: asDate(initial),
      firstDate: asDate(first),
      lastDate: asDate(today.addDays(365)),
    );
    if (picked != null && mounted) {
      setState(() => _examDate = CalendarDate.of(picked));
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
            examDate: _examDate!,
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
    final date = _examDate;
    final dateError = _submitted ? _dateError : null;
    final hoursError = _weekly.validate();
    final error = _error;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Exam date', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: _saving ? null : _pickDate,
          icon: const Icon(Icons.event),
          label: Text(
            date == null
                ? 'Choose exam date'
                : '${formatDate(date, thisYear: today.year)} · in '
                      '${today.daysUntil(date)} days',
          ),
        ),
        if (dateError != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              dateError,
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        const SizedBox(height: 20),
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
