import 'package:material_ui/material_ui.dart';

import '../../../app/theme.dart';
import '../../../core/db/study_plan_repository.dart';
import '../../../core/planner/planner.dart';
import '../data/plan_format.dart';
import 'plan_calendar.dart';

const _months = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

/// The big calendar with a small month calendar beside it (on the right
/// when there is room, above it otherwise). Picking a day in the small one
/// selects it and scrolls the big one to it.
class CalendarWithMonth extends StatefulWidget {
  const CalendarWithMonth({
    super.key,
    required this.plans,
    required this.today,
    required this.selected,
    required this.onSelect,
    this.courseNames = const {},
  });

  final List<StudyPlanView> plans;
  final Map<String, String> courseNames;
  final CalendarDate today;
  final CalendarDate? selected;
  final ValueChanged<CalendarDate> onSelect;

  @override
  State<CalendarWithMonth> createState() => _CalendarWithMonthState();
}

class _CalendarWithMonthState extends State<CalendarWithMonth> {
  final _cells = <CalendarDate, GlobalKey>{};

  void _jump(CalendarDate date) {
    if (date != widget.selected) widget.onSelect(date);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _cells[date]?.currentContext;
      if (target == null || !target.mounted) return;
      Scrollable.ensureVisible(
        target,
        alignment: 0.3,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final big = PlanCalendar(
      plans: widget.plans,
      courseNames: widget.courseNames,
      today: widget.today,
      selected: widget.selected,
      onSelect: widget.onSelect,
      cellKeys: _cells,
    );
    final small = MonthCalendar(
      plans: widget.plans,
      today: widget.today,
      selected: widget.selected,
      onSelect: _jump,
    );
    return LayoutBuilder(
      builder: (context, c) {
        if (c.maxWidth < 760) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: SizedBox(width: 280, child: small),
              ),
              const SizedBox(height: 16),
              big,
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: big),
            const SizedBox(width: 20),
            SizedBox(width: 260, child: small),
          ],
        );
      },
    );
  }
}

/// One month at a time, with arrows to the previous and next month. Days
/// wear the big calendar's colours: a tint and underline per phase, solid
/// ink on exam days.
class MonthCalendar extends StatefulWidget {
  const MonthCalendar({
    super.key,
    required this.plans,
    required this.today,
    required this.selected,
    required this.onSelect,
  });

  final List<StudyPlanView> plans;
  final CalendarDate today;
  final CalendarDate? selected;
  final ValueChanged<CalendarDate> onSelect;

  @override
  State<MonthCalendar> createState() => _MonthCalendarState();
}

class _MonthCalendarState extends State<MonthCalendar> {
  late int _year;
  late int _month;

  @override
  void initState() {
    super.initState();
    final shown = widget.selected ?? widget.today;
    _year = shown.year;
    _month = shown.month;
  }

  void _step(int by) => setState(() {
    final m = _month - 1 + by;
    _year += (m / 12).floor();
    _month = m % 12 + 1;
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = AppPalette.of(context);
    final phases = PhaseColors.of(context);
    final byDay = <CalendarDate, List<StudyTaskView>>{};
    final exams = <CalendarDate>{};
    for (final plan in widget.plans) {
      for (final t in plan.tasks) {
        (byDay[t.date] ??= []).add(t);
      }
      if (plan.examDateOrNull case final e?) exams.add(e);
    }
    final first = CalendarDate(_year, _month, 1);
    final gridStart = first.addDays(1 - first.weekday);
    final label = '${_months[_month - 1]} $_year';

    Widget day(CalendarDate date) {
      if (date.month != _month) return const SizedBox.shrink();
      final isExam = exams.contains(date);
      final phase = mainPhase(byDay[date] ?? const []);
      final color = isExam || phase == null ? null : phases.forPhase(phase);
      final fill = isExam
          ? palette.ink
          : color == null
          ? null
          : Color.alphaBlend(color.withValues(alpha: 0.22), palette.raised);
      final isToday = date == widget.today;
      final isSelected = date == widget.selected;
      return Padding(
        padding: const EdgeInsets.all(1.5),
        child: Tooltip(
          message: [
            formatDate(date, thisYear: widget.today.year),
            if (isExam) 'Exam',
          ].join(' · '),
          child: InkWell(
            key: ValueKey('month-day-$date'),
            borderRadius: BorderRadius.circular(6),
            onTap: () => widget.onSelect(date),
            child: Container(
              clipBehavior: Clip.antiAlias,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: fill,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                  color: isSelected
                      ? (isExam ? theme.colorScheme.outline : palette.ink)
                      : isToday
                      ? theme.colorScheme.outline
                      : Colors.transparent,
                  width: isSelected ? 2 : 1,
                ),
              ),
              foregroundDecoration: color == null
                  ? null
                  : BoxDecoration(
                      border: Border(
                        bottom: BorderSide(color: color, width: 3),
                      ),
                    ),
              child: Text(
                '${date.day}',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: isExam ? palette.raised : palette.ink,
                  fontWeight: isToday || isExam ? FontWeight.w700 : null,
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                IconButton(
                  tooltip: 'Previous month',
                  icon: const Icon(Icons.chevron_left),
                  onPressed: () => _step(-1),
                ),
                Expanded(
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                if (_year != widget.today.year || _month != widget.today.month)
                  IconButton(
                    tooltip: 'Back to this month',
                    icon: const Icon(Icons.today_outlined, size: 20),
                    onPressed: () => setState(() {
                      _year = widget.today.year;
                      _month = widget.today.month;
                    }),
                  ),
                IconButton(
                  tooltip: 'Next month',
                  icon: const Icon(Icons.chevron_right),
                  onPressed: () => _step(1),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                for (var d = 1; d <= 7; d++)
                  Expanded(
                    child: Center(
                      child: Text(
                        weekdayName(d).substring(0, 2),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: palette.muted,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            for (var w = 0; w < 6; w++)
              if (gridStart.addDays(w * 7).month == _month ||
                  gridStart.addDays(w * 7 + 6).month == _month)
                SizedBox(
                  height: 32,
                  child: Row(
                    children: [
                      for (var d = 0; d < 7; d++)
                        Expanded(child: day(gridStart.addDays(w * 7 + d))),
                    ],
                  ),
                ),
          ],
        ),
      ),
    );
  }
}
