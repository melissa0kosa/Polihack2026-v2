import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../../core/db/study_plan_repository.dart';
import '../../../core/planner/planner.dart';
import '../data/plan_format.dart';

/// Month-style grid from the plans' first day to the last exam: planned time
/// per day, coloured by phase. Tapping a day selects it. Shows one course's
/// plan or several together (#245).
class PlanCalendar extends StatelessWidget {
  const PlanCalendar({
    super.key,
    required this.plans,
    required this.today,
    required this.selected,
    required this.onSelect,
    this.courseNames = const {},
  });

  final List<StudyPlanView> plans;

  /// Course names by id, for the exam days' tooltips.
  final Map<String, String> courseNames;
  final CalendarDate today;
  final CalendarDate? selected;
  final ValueChanged<CalendarDate> onSelect;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final byDay = <CalendarDate, List<StudyTaskView>>{};
    // Exam days, with the courses that have their exam then.
    final exams = <CalendarDate, List<String>>{};
    var first = today;
    var last = today;
    for (final plan in plans) {
      for (final task in plan.tasks) {
        (byDay[task.date] ??= []).add(task);
      }
      if (plan.examDateOrNull case final exam?) {
        (exams[exam] ??= []).add(courseNames[plan.courseId] ?? '');
      }
      for (final date in [
        plan.startDate,
        if (plan.tasks.isNotEmpty) plan.tasks.first.date,
      ]) {
        if (date.compareTo(first) < 0) first = date;
      }
      // Up to the exam or target date, and at least to the last task (an
      // open-ended goal has no date).
      for (final date in [
        planDeadline(plan),
        if (plan.tasks.isNotEmpty) plan.tasks.last.date,
      ]) {
        if (date != null && date.compareTo(last) > 0) last = date;
      }
    }
    final gridStart = first.addDays(1 - first.weekday);
    final weeks = (gridStart.daysUntil(last) ~/ 7) + 1;

    Color? phaseColor(String phase) => switch (phase) {
      'learn' => scheme.primaryContainer,
      'review' => scheme.secondaryContainer,
      'final' => scheme.tertiaryContainer,
      _ => null,
    };

    Widget cell(CalendarDate date) {
      if (date.compareTo(first) < 0 || date.compareTo(last) > 0) {
        return const SizedBox.shrink();
      }
      final tasks = byDay[date] ?? const [];
      final minutes = tasks.fold<int>(0, (s, t) => s + t.estimatedMinutes);
      final examCourses = exams[date];
      final isExam = examCourses != null;
      final allDone = tasks.isNotEmpty && tasks.every((t) => t.isDone);
      // The phase with the most time that day.
      final phases = <String, int>{};
      for (final t in tasks) {
        phases[t.phase] = (phases[t.phase] ?? 0) + t.estimatedMinutes;
      }
      final phase = phases.entries.isEmpty
          ? null
          : phases.entries.reduce((a, b) => b.value > a.value ? b : a).key;
      final background = isExam
          ? scheme.errorContainer
          : phase == null
          ? null
          : phaseColor(phase);
      final foreground = isExam ? scheme.onErrorContainer : null;
      final isSelected = date == selected;
      final names = examCourses?.where((n) => n.isNotEmpty).join(', ');
      return Tooltip(
        message: [
          formatDate(date, thisYear: today.year),
          if (names != null && names.isNotEmpty) 'Exam: $names',
        ].join(' · '),
        child: InkWell(
          key: ValueKey('day-$date'),
          borderRadius: BorderRadius.circular(8),
          onTap: () => onSelect(date),
          child: Container(
            decoration: BoxDecoration(
              color: background,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: isSelected
                    ? scheme.primary
                    : date == today
                    ? scheme.outline
                    : Colors.transparent,
                width: isSelected ? 2 : 1,
              ),
            ),
            padding: const EdgeInsets.all(4),
            // Narrow windows: shrink the text instead of overflowing.
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    date.day == 1 || date == first
                        ? '${date.day} ${formatDate(date).split(' ').last}'
                        : '${date.day}',
                    style: TextStyle(
                      color: foreground,
                      fontWeight: date == today ? FontWeight.bold : null,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.fade,
                    softWrap: false,
                  ),
                  if (isExam)
                    Text(
                      'Exam',
                      style: TextStyle(fontSize: 11, color: foreground),
                    )
                  else if (allDone)
                    const Icon(Icons.check, size: 14)
                  else if (minutes > 0)
                    Text(
                      minutes >= 60
                          ? '${(minutes / 60).toStringAsFixed(minutes % 60 == 0 ? 0 : 1)}h'
                          : '${minutes}m',
                      style: const TextStyle(fontSize: 11),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Column(
      children: [
        Row(
          children: [
            for (var d = 1; d <= 7; d++)
              Expanded(
                child: Center(
                  child: Text(
                    weekdayName(d),
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        for (var w = 0; w < min(weeks, 60); w++)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: SizedBox(
              height: 48,
              child: Row(
                children: [
                  for (var d = 0; d < 7; d++)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: cell(gridStart.addDays(w * 7 + d)),
                      ),
                    ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 4,
          children: [
            _Legend(color: scheme.primaryContainer, label: 'Learn'),
            _Legend(color: scheme.secondaryContainer, label: 'Review'),
            _Legend(color: scheme.tertiaryContainer, label: 'Final'),
            _Legend(color: scheme.errorContainer, label: 'Exam'),
          ],
        ),
      ],
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 12,
        height: 12,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(3),
        ),
      ),
      const SizedBox(width: 4),
      Text(label, style: Theme.of(context).textTheme.labelSmall),
    ],
  );
}
