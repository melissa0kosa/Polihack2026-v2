import '../../../app/theme.dart';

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
    this.cellKeys,
  });

  final List<StudyPlanView> plans;

  /// Filled with a key per shown day, so a day can be scrolled into view.
  final Map<CalendarDate, GlobalKey>? cellKeys;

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

    final phases = PhaseColors.of(context);
    final palette = AppPalette.of(context);

    Widget cell(CalendarDate date) {
      if (date.compareTo(first) < 0 || date.compareTo(last) > 0) {
        return const SizedBox.shrink();
      }
      final tasks = byDay[date] ?? const [];
      final minutes = tasks.fold<int>(0, (s, t) => s + t.estimatedMinutes);
      final examCourses = exams[date];
      final isExam = examCourses != null;
      final allDone = tasks.isNotEmpty && tasks.every((t) => t.isDone);
      final phase = mainPhase(tasks);
      final strip = isExam || phase == null ? null : phases.forPhase(phase);
      // Exam days: solid ink, so they stand out by lightness, not hue.
      final background = isExam
          ? palette.ink
          : strip == null
          ? null
          : Color.alphaBlend(strip.withValues(alpha: 0.18), palette.raised);
      final foreground = isExam ? palette.raised : null;
      final isSelected = date == selected;
      final names = examCourses?.where((n) => n.isNotEmpty).join(', ');
      return Tooltip(
        key: cellKeys?.putIfAbsent(date, GlobalKey.new),
        message: [
          formatDate(date, thisYear: today.year),
          if (names != null && names.isNotEmpty) 'Exam: $names',
        ].join(' · '),
        child: InkWell(
          key: ValueKey('day-$date'),
          borderRadius: BorderRadius.circular(8),
          onTap: () => onSelect(date),
          child: Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: background,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: isSelected
                    ? (isExam ? scheme.outline : scheme.primary)
                    : date == today
                    ? scheme.outline
                    : Colors.transparent,
                width: isSelected ? 2 : 1,
              ),
            ),
            foregroundDecoration: strip == null
                ? null
                : BoxDecoration(
                    border: Border(bottom: BorderSide(color: strip, width: 4)),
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
                    Icon(Icons.check, size: 14, color: palette.ink)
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
            _Legend(color: phases.learn, label: 'Learn'),
            _Legend(color: phases.review, label: 'Review'),
            _Legend(color: phases.finalPhase, label: 'Final'),
            _Legend(color: palette.ink, label: 'Exam'),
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

/// The study phases' colours: blue, orange and aqua, a set that stays apart
/// in colour-blind vision too (checked against the card surface in light and
/// dark). Exam days are not a hue: they are solid ink.
class PhaseColors {
  const PhaseColors({
    required this.learn,
    required this.review,
    required this.finalPhase,
  });

  static const light = PhaseColors(
    learn: Color(0xFF257DE0),
    review: Color(0xFFF47230),
    finalPhase: Color(0xFF00B894),
  );
  static const dark = PhaseColors(
    learn: Color(0xFF338CED),
    review: Color(0xFFE76624),
    finalPhase: Color(0xFF00A888),
  );

  static PhaseColors of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? dark : light;

  final Color learn;
  final Color review;
  final Color finalPhase;

  /// A phase's colour (`learn` / `review` / `final`), or null for others.
  Color? forPhase(String phase) => switch (phase) {
    'learn' => learn,
    'review' => review,
    'final' => finalPhase,
    _ => null,
  };
}

/// The phase with the most planned time among [tasks], or null.
String? mainPhase(List<StudyTaskView> tasks) {
  final byPhase = <String, int>{};
  for (final t in tasks) {
    byPhase[t.phase] = (byPhase[t.phase] ?? 0) + t.estimatedMinutes;
  }
  return byPhase.entries.isEmpty
      ? null
      : byPhase.entries.reduce((a, b) => b.value > a.value ? b : a).key;
}
