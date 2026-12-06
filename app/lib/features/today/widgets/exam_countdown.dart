import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../study_plan/data/plan_format.dart';
import '../../study_plan/data/study_plan_providers.dart';
import '../data/upcoming_exams.dart';

/// "Upcoming exams" on Today: a countdown card per course with an exam,
/// soonest first. Nothing at all when no exam is coming.
class ExamCountdown extends ConsumerWidget {
  const ExamCountdown({super.key});

  /// The most cards shown; the rest are counted below them.
  static const shown = 4;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final exams = ref.watch(upcomingExamsProvider).value ?? const [];
    if (exams.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final more = exams.length - shown;
    return Padding(
      padding: const EdgeInsets.only(bottom: 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Upcoming exams', style: theme.textTheme.labelMedium),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, c) {
              final columns = c.maxWidth >= 720
                  ? 4
                  : c.maxWidth >= 440
                  ? 2
                  : 1;
              const gap = 12.0;
              final width = (c.maxWidth - gap * (columns - 1)) / columns;
              return Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final e in exams.take(shown))
                    SizedBox(
                      width: width,
                      child: _ExamCard(exam: e, oneLine: columns > 1),
                    ),
                ],
              );
            },
          ),
          if (more > 0) ...[
            const SizedBox(height: 8),
            Text(
              more == 1 ? '1 more exam' : '$more more exams',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ],
      ),
    );
  }
}

/// "Today", "Tomorrow" or "12 days": what the card's big figure says.
@visibleForTesting
({String figure, String unit}) countdownLabel(int daysLeft) =>
    switch (daysLeft) {
      0 => (figure: 'Today', unit: ''),
      1 => (figure: '1', unit: 'day'),
      _ => (figure: '$daysLeft', unit: 'days'),
    };

class _ExamCard extends ConsumerWidget {
  const _ExamCard({required this.exam, required this.oneLine});

  final UpcomingExam exam;

  /// Side by side, names stay on one line so the cards line up; the
  /// tooltip and the screen-reader label give the full name.
  final bool oneLine;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final label = countdownLabel(exam.daysLeft);
    final when = exam.daysLeft == 0
        ? 'today'
        : exam.daysLeft == 1
        ? 'tomorrow'
        : 'in ${exam.daysLeft} days';
    return Semantics(
      button: true,
      label:
          '${exam.courseName} exam $when, ${formatDate(exam.date)}. '
          'Open the study plan',
      excludeSemantics: true,
      child: Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            ref.read(selectedPlanCourseProvider.notifier).select(exam.courseId);
            context.go('/plan');
          },
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(label.figure, style: theme.textTheme.headlineMedium),
                    if (label.unit.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      Text(label.unit, style: theme.textTheme.titleSmall),
                    ],
                  ],
                ),
                const SizedBox(height: 8),
                Tooltip(
                  message: oneLine ? exam.courseName : '',
                  child: Text(
                    exam.courseName,
                    style: theme.textTheme.titleSmall,
                    maxLines: oneLine ? 1 : 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(height: 2),
                Text(formatDate(exam.date), style: theme.textTheme.bodySmall),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
