import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme.dart';
import '../../study_plan/data/plan_format.dart';
import '../data/progress_stats.dart';

/// The two analytics on Today: the plan's progress ring and the week's
/// productivity chart, side by side (stacked on narrow windows).
class ProgressCharts extends ConsumerWidget {
  const ProgressCharts({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stats = ref.watch(progressStatsProvider).value;
    if (stats == null) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, c) {
        const gap = 12.0;
        final wide = c.maxWidth >= 560;
        final ring = _PlanRing(stats: stats);
        final bars = _Productivity(stats: stats);
        if (!wide) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ring,
              const SizedBox(height: gap),
              bars,
            ],
          );
        }
        return IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(flex: 2, child: ring),
              const SizedBox(width: gap),
              Expanded(flex: 3, child: bars),
            ],
          ),
        );
      },
    );
  }
}

/// Just the ring: today's planned minutes done (Today's top row).
class TodayRing extends ConsumerWidget {
  const TodayRing({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stats = ref.watch(progressStatsProvider).value;
    return stats == null ? const SizedBox.shrink() : _PlanRing(stats: stats);
  }
}

/// Just the week's bars: minutes studied per day.
class WeekBars extends ConsumerWidget {
  const WeekBars({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stats = ref.watch(progressStatsProvider).value;
    return stats == null
        ? const SizedBox.shrink()
        : _Productivity(stats: stats);
  }
}

/// The chart colours: the palette's ink, and a lighter (dark mode: darker)
/// step of the same hue for the ring's track. Validated against the card
/// surface in both modes (one hue, track contrast >= 2:1).
({Color fill, Color track, Color grid}) _colors(BuildContext context) {
  final p = AppPalette.of(context);
  final dark = Theme.of(context).brightness == Brightness.dark;
  return (
    fill: p.ink,
    track: dark ? const Color(0xFF6E6A62) : const Color(0xFFA3AAB2),
    grid: p.border,
  );
}

class _ChartCard extends StatelessWidget {
  const _ChartCard({required this.title, required this.child, this.figure});

  final String title;
  final String? figure;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Expanded(
                  child: Text(title, style: theme.textTheme.titleMedium),
                ),
                if (figure != null)
                  Text(figure!, style: theme.textTheme.titleMedium),
              ],
            ),
            const SizedBox(height: 12),
            Expanded(
              child: SizedBox(width: double.infinity, child: child),
            ),
          ],
        ),
      ),
    );
  }
}

/// Today's plan as a ring: minutes done of minutes planned.
class _PlanRing extends StatelessWidget {
  const _PlanRing({required this.stats});

  final ProgressStats stats;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = _colors(context);
    final planned = stats.plannedToday;
    final done = math.min(stats.doneToday, planned);
    final share = planned == 0 ? 0.0 : done / planned;
    final percent = (share * 100).round();
    final label = planned == 0
        ? 'No plan for today'
        : '${formatMinutes(done)} of ${formatMinutes(planned)} done';

    final ring = Tooltip(
      message: label,
      child: Semantics(
        label: planned == 0
            ? "Today's plan: no tasks planned"
            : "Today's plan: $label, $percent percent",
        child: ExcludeSemantics(
          child: SizedBox.square(
            dimension: 112,
            child: CustomPaint(
              painter: _RingPainter(
                share: share,
                fill: colors.fill,
                track: colors.track,
              ),
              child: Center(
                child: Text(
                  planned == 0 ? '–' : '$percent%',
                  style: theme.textTheme.headlineSmall,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final left = planned - done;
    // The ring with its figures beside it, so the card has no empty half.
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            ring,
            const SizedBox(width: 20),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text("Today's plan", style: theme.textTheme.titleMedium),
                  const SizedBox(height: 6),
                  if (planned == 0) ...[
                    Text(
                      'No tasks for today yet.',
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton(
                      onPressed: () => context.go('/plan'),
                      child: const Text('Make a plan'),
                    ),
                  ] else
                    ExcludeSemantics(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            done == planned ? 'All done' : label,
                            style: theme.textTheme.bodyMedium,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            done == planned
                                ? 'Nice work today.'
                                : '${formatMinutes(left)} to go',
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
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

class _RingPainter extends CustomPainter {
  _RingPainter({required this.share, required this.fill, required this.track});

  static const _stroke = 10.0;

  final double share;
  final Color fill;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    final side = math.min(size.width, size.height);
    final rect = Rect.fromCenter(
      center: size.center(Offset.zero),
      width: side - _stroke,
      height: side - _stroke,
    );
    Paint stroke(Color c) => Paint()
      ..color = c
      ..style = PaintingStyle.stroke
      ..strokeWidth = _stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, 0, 2 * math.pi, false, stroke(track));
    if (share > 0) {
      // From 12 o'clock, clockwise.
      canvas.drawArc(
        rect,
        -math.pi / 2,
        2 * math.pi * share.clamp(0, 1),
        false,
        stroke(fill),
      );
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.share != share || old.fill != fill || old.track != track;
}

/// Minutes studied on each of the last 7 days, as columns.
class _Productivity extends StatelessWidget {
  const _Productivity({required this.stats});

  final ProgressStats stats;

  /// A round top for the axis: 30 min, 1 h, 2 h, … above the busiest day.
  static int _scaleTop(int most) {
    for (final m in const [30, 60, 120, 180, 240, 360, 480, 720]) {
      if (most <= m) return m;
    }
    return ((most + 59) ~/ 60) * 60;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = _colors(context);
    final days = stats.days;
    final top = _scaleTop(days.map((d) => d.minutes).fold(0, math.max));
    final week = stats.weekMinutes;
    final axisStyle = theme.textTheme.labelSmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );

    return SizedBox(
      height: 220,
      child: _ChartCard(
        title: 'Productivity',
        figure: week == 0 ? null : '${formatMinutes(week)} this week',
        child: Semantics(
          label:
              'Minutes studied, last 7 days: '
              '${days.map((d) => '${weekdayName(d.date.weekday)} ${d.minutes}').join(', ')}',
          child: ExcludeSemantics(
            child: Column(
              children: [
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // The scale: the top line's value.
                      SizedBox(
                        width: 48,
                        child: Align(
                          alignment: Alignment.topLeft,
                          child: Text(formatMinutes(top), style: axisStyle),
                        ),
                      ),
                      Expanded(
                        child: CustomPaint(
                          painter: _GridPainter(colors.grid),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              for (final d in days)
                                Expanded(
                                  child: _Bar(
                                    share: d.minutes / top,
                                    color: colors.fill,
                                    tooltip:
                                        '${formatDate(d.date)}: '
                                        '${d.minutes == 0 ? 'nothing' : formatMinutes(d.minutes)}',
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    const SizedBox(width: 48),
                    for (final (i, d) in days.indexed)
                      Expanded(
                        child: Text(
                          weekdayName(d.date.weekday),
                          textAlign: TextAlign.center,
                          style: i == days.length - 1
                              ? axisStyle?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: theme.colorScheme.onSurface,
                                )
                              : axisStyle,
                        ),
                      ),
                  ],
                ),
                if (week == 0) ...[
                  const SizedBox(height: 6),
                  Text(
                    'Done plan tasks show up here.',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One day's column: at most 24 px wide, rounded top, square at the base.
class _Bar extends StatelessWidget {
  const _Bar({required this.share, required this.color, required this.tooltip});

  final double share;
  final Color color;
  final String tooltip;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    // The whole column is the hover target, not just the bar.
    child: LayoutBuilder(
      builder: (context, c) {
        final height = c.maxHeight * share.clamp(0, 1);
        return Align(
          alignment: Alignment.bottomCenter,
          child: Container(
            width: math.min(24, c.maxWidth - 8),
            height: height,
            decoration: BoxDecoration(
              color: color,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(4),
              ),
            ),
          ),
        );
      },
    ),
  );
}

/// Hairline baseline and top line, solid, one step off the surface.
class _GridPainter extends CustomPainter {
  _GridPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1;
    canvas.drawLine(Offset.zero, Offset(size.width, 0), paint);
    canvas.drawLine(
      Offset(0, size.height - 0.5),
      Offset(size.width, size.height - 0.5),
      paint,
    );
  }

  @override
  bool shouldRepaint(_GridPainter old) => old.color != color;
}
