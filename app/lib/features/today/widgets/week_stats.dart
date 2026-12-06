import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme.dart';
import '../../../core/planner/planner.dart';
import '../../study_plan/data/plan_format.dart';
import '../data/progress_stats.dart';
import 'empty_hint.dart';
import '../../../app/theme_soft.dart';

/// A row of small figures about the last seven days.
class WeekStats extends ConsumerWidget {
  const WeekStats({super.key, this.columns = 4});

  final int columns;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stats = ref.watch(progressStatsProvider).value;
    if (stats == null) return const SizedBox.shrink();
    final s = weekFigures(stats);
    // Four tiles of zeros say nothing; one line says what to do.
    if (s.week == 0 && s.studied == 0) {
      return EmptyHint(
        icon: Icons.local_fire_department_outlined,
        message:
            'No study yet this week. Ten minutes of flashcards starts '
            'a streak.',
        action: 'Review flashcards',
        onPressed: () => context.go('/today/flashcards'),
      );
    }
    const days = [
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday',
    ];
    final tiles = [
      _Stat(
        icon: Icons.schedule_outlined,
        label: 'This week',
        value: formatMinutes(s.week),
      ),
      _Stat(
        icon: Icons.local_fire_department_outlined,
        spark: true,
        label: 'Streak',
        value: s.streak == 1 ? '1 day' : '${s.streak} days',
      ),
      _Stat(
        icon: Icons.emoji_events_outlined,
        label: 'Best day',
        value: s.best == null ? '–' : days[s.best!.date.weekday - 1],
      ),
      _Stat(
        icon: Icons.check_circle_outline,
        label: 'Days studied',
        value: '${s.studied} of 7',
      ),
    ];
    const gap = 12.0;
    return Column(
      children: [
        for (var i = 0; i < tiles.length; i += columns) ...[
          if (i > 0) const SizedBox(height: gap),
          Row(
            children: [
              for (var j = i; j < i + columns; j++) ...[
                if (j > i) const SizedBox(width: gap),
                Expanded(child: j < tiles.length ? tiles[j] : const SizedBox()),
              ],
            ],
          ),
        ],
      ],
    );
  }
}

/// The figures behind [WeekStats]: minutes this week, days in a row with
/// study up to today (a today with nothing yet doesn't break it), the
/// busiest day, and how many of the seven days had any.
@visibleForTesting
({int week, int streak, ({CalendarDate date, int minutes})? best, int studied})
weekFigures(ProgressStats stats) {
  final days = stats.days;
  var streak = 0;
  for (var i = days.length - 1; i >= 0; i--) {
    if (days[i].minutes > 0) {
      streak++;
    } else if (i != days.length - 1) {
      break;
    }
  }
  ({CalendarDate date, int minutes})? best;
  for (final d in days) {
    if (d.minutes > 0 && (best == null || d.minutes > best.minutes)) best = d;
  }
  return (
    week: stats.weekMinutes,
    streak: streak,
    best: best,
    studied: days.where((d) => d.minutes > 0).length,
  );
}

class _Stat extends StatelessWidget {
  const _Stat({
    required this.icon,
    required this.label,
    required this.value,
    this.spark = false,
  });

  final IconData icon;

  /// Amber icon chip: only the streak, so one figure stands out.
  final bool spark;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = AppPalette.of(context);
    return Semantics(
      label: '$label: $value',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: p.raised,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Soft.hairline(p.border)),
          boxShadow: Soft.shadows(context),
        ),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: spark ? p.sparkSoft : p.accentSoft,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(icon, size: 20, color: spark ? p.spark : p.accent),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    value,
                    style: theme.textTheme.titleMedium,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    label,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: p.subtle,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
