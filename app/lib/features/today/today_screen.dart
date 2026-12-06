import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../account/data/account_providers.dart';
import '../shell/info_tag.dart';
import '../shell/page_width.dart';
import '../shell/study_pattern.dart';
import 'data/today_content.dart';
import 'data/today_session.dart';
import 'data/upcoming_exams.dart';
import 'widgets/exam_countdown.dart';
import 'widgets/progress_charts.dart';
import 'widgets/update_banner.dart';
import 'widgets/week_stats.dart';
import 'widgets/today_tasks.dart';
import '../../app/theme_soft.dart';

/// Home: one suggested next step, then a menu with one tile per tool. Each
/// tool opens on its own page.
class TodayScreen extends ConsumerWidget {
  const TodayScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final session = ref.watch(todaySessionProvider);
    final nextPath = session.next?.kind.path;

    final content = ref.watch(todayContentProvider);
    final today = content.value;
    final loading = content.isLoading && today == null;
    final cardsTotal = today?.cards.length ?? 0;
    final cardIds = {...?today?.cards.map((c) => c.id)};
    final mastered = session.mastered.where(cardIds.contains).length;
    final questionsTotal = today?.questions.length ?? 0;
    String orEmpty(String status, {required bool empty, String? none}) =>
        loading
        ? 'Loading…'
        : today == null
        ? 'No lecture ready yet'
        : empty
        ? (none ?? status)
        : status;
    final tools = [
      _Tool(
        path: '/today/plan',
        icon: Icons.timer_outlined,
        title: 'Plan your session',
        description: 'Pick 25, 45 or 90 minutes and shape the blocks.',
        status:
            '${session.length} min · '
            '${session.blocks.where((b) => b.done).length} / '
            '${session.blocks.length} done',
      ),
      _Tool(
        path: '/today/summary',
        icon: Icons.notes_outlined,
        title: 'Lecture summary',
        description: 'Key takeaways and definitions from the lecture.',
        status: orEmpty(
          session.notesRead ? 'Read' : today?.lectureTitle ?? '',
          empty: today?.note == null,
          none: 'No summary yet',
        ),
      ),
      _Tool(
        path: '/today/flashcards',
        icon: Icons.style_outlined,
        title: 'Flashcards',
        description: 'Flip each card and mark what you already know.',
        status: orEmpty(
          '$mastered / $cardsTotal mastered',
          empty: cardsTotal == 0,
          none: 'No cards yet',
        ),
      ),
      _Tool(
        path: '/today/quiz',
        icon: Icons.quiz_outlined,
        title: 'Quick quiz',
        description: 'A few questions with instant feedback.',
        status: orEmpty(
          session.quizCorrect == null
              ? '$questionsTotal questions'
              : 'Last score ${session.quizCorrect} / ${session.quizTotal}',
          empty: questionsTotal == 0,
          none: 'No questions yet',
        ),
      ),
    ];

    final hasExams =
        (ref.watch(upcomingExamsProvider).value ?? const []).isNotEmpty;

    return Scaffold(
      appBar: AppBar(title: const Text('Today')),
      body: SingleChildScrollView(
        // Grows with the window (#366).
        child: PageFrame(
          kind: PageKind.wide,
          child: Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 32),
            // A dashboard in two columns: what to do (next step, today's
            // tasks, tools) on the left; how it's going and what's ahead
            // (ring, figures, exams, the week) on the right. Narrow windows
            // stack them, doing first.
            child: LayoutBuilder(
              builder: (context, c) {
                final wide = c.maxWidth >= 900;
                const gap = 16.0;
                const section = 28.0;
                final name = _firstName(ref);
                final doing = [
                  _UpNext(session: session),
                  const SizedBox(height: gap),
                  const TodayTasks(),
                  const SizedBox(height: section),
                  _Section(
                    title: 'Study tools',
                    subtitle: today == null
                        ? null
                        : 'From ${today.lectureTitle}',
                    child: _ToolGrid(
                      tools: tools,
                      suggested: nextPath,
                      columns: c.maxWidth >= 400 ? 2 : 1,
                    ),
                  ),
                ];
                final going = [
                  const TodayRing(),
                  const SizedBox(height: gap),
                  WeekStats(columns: wide || c.maxWidth < 760 ? 2 : 4),
                  if (hasExams) ...[
                    const SizedBox(height: section),
                    _Section(
                      title: 'Upcoming exams',
                      child: const ExamCountdown.list(),
                    ),
                  ],
                  const SizedBox(height: section),
                  _Section(title: 'This week', child: const WeekBars()),
                ];
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.end,
                      spacing: 12,
                      children: [
                        Text(
                          name == null ? _greeting() : '${_greeting()}, $name',
                          style: theme.textTheme.headlineMedium,
                        ),
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text(
                            _date(),
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: AppPalette.of(context).muted,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    const UpdateBanner(),
                    if (wide)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            flex: 3,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: doing,
                            ),
                          ),
                          const SizedBox(width: 24),
                          Expanded(
                            flex: 2,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: going,
                            ),
                          ),
                        ],
                      )
                    else ...[
                      ...doing,
                      const SizedBox(height: section),
                      ...going,
                    ],
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  /// The signed-in person's first name, if they gave one.
  static String? _firstName(WidgetRef ref) {
    final name = ref.watch(accountUserProvider).value?.name?.trim();
    if (name == null || name.isEmpty) return null;
    return name.split(RegExp(r'\s+')).first;
  }
}

/// A titled part of Today.
class _Section extends StatelessWidget {
  const _Section({required this.title, required this.child, this.subtitle});

  final String title;
  final String? subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(title, style: Theme.of(context).textTheme.titleMedium),
      if (subtitle case final sub?) ...[
        const SizedBox(height: 2),
        Text(
          sub,
          style: Theme.of(context).textTheme.bodySmall,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ],
      const SizedBox(height: 12),
      child,
    ],
  );
}

/// The four tools as equal tiles, in [columns] columns.
class _ToolGrid extends StatelessWidget {
  const _ToolGrid({
    required this.tools,
    required this.suggested,
    required this.columns,
  });

  final List<_Tool> tools;
  final String? suggested;
  final int columns;

  @override
  Widget build(BuildContext context) {
    const gap = 12.0;
    final rows = <List<_Tool>>[
      for (var i = 0; i < tools.length; i += columns)
        tools.sublist(i, (i + columns).clamp(0, tools.length)),
    ];
    return Column(
      children: [
        for (final (i, row) in rows.indexed) ...[
          if (i > 0) const SizedBox(height: gap),
          // Same height across a row, whatever the text.
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var j = 0; j < columns; j++) ...[
                  if (j > 0) const SizedBox(width: gap),
                  Expanded(
                    child: j < row.length
                        ? _ToolTile(
                            tool: row[j],
                            suggested: row[j].path == suggested,
                          )
                        : const SizedBox.shrink(),
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// The suggested next step: the first open block of the plan.
class _UpNext extends ConsumerWidget {
  const _UpNext({required this.session});

  final TodaySession session;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final p = AppPalette.of(context);
    final notifier = ref.read(todaySessionProvider.notifier);
    final next = session.next;
    final total = session.blocks.length;
    final done = session.blocks.where((b) => b.done).length;
    final planned = session.plannedMinutes;

    final Widget action;
    final String title;
    final String detail;
    if (next == null) {
      title = 'Session complete';
      detail = 'You did all $total blocks. Plan another round when ready.';
      action = OutlinedButton(
        onPressed: () => notifier.pickLength(session.length),
        child: const Text('Start a new session'),
      );
    } else {
      final path = next.kind.path;
      title = next.title;
      detail = '${next.minutes} min · ${_why(next.kind)}';
      action = path == null
          ? FilledButton.icon(
              onPressed: () => notifier.toggle(session.blocks.indexOf(next)),
              icon: const Icon(Icons.check),
              label: const Text('Break done'),
            )
          : FilledButton.icon(
              onPressed: () => context.go(path),
              icon: const Icon(Icons.play_arrow),
              label: const Text('Start'),
            );
    }

    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: p.sparkSoft,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: Soft.hairline(Color.lerp(p.border, p.spark, 0.4)!),
        ),
        boxShadow: Soft.shadows(context),
      ),
      child: Stack(
        children: [
          // The bulb's glow, very soft, from the corner away from the text.
          const Positioned.fill(child: SparkGlow(center: Alignment(1.2, 1.4))),
          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        next == null
                            ? 'All done'
                            : 'Next up · step ${done + 1} of $total',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: p.spark,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () => context.go('/today/plan'),
                      child: const Text('Change plan'),
                    ),
                  ],
                ),
                Row(
                  children: [
                    Icon(
                      next?.kind.icon ?? Icons.check_circle_outline,
                      color: next == null ? p.done : p.spark,
                      size: 28,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(title, style: theme.textTheme.headlineSmall),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(detail, style: theme.textTheme.bodyMedium),
                const SizedBox(height: 16),
                // The whole session at a glance: each block, done or not.
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final b in session.blocks)
                      _StepChip(block: b, current: identical(b, next)),
                  ],
                ),
                const SizedBox(height: 16),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.end,
                  spacing: 16,
                  runSpacing: 12,
                  children: [
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 420),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          LinearProgressIndicator(
                            value: planned == 0
                                ? 0
                                : session.doneMinutes / planned,
                            backgroundColor: p.raised,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '${session.doneMinutes} of $planned min done',
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    action,
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static String _why(BlockKind kind) => switch (kind) {
    BlockKind.flashcards => 'warm up by recalling what you know',
    BlockKind.notes => 'fill the gaps the cards showed',
    BlockKind.quiz => 'check it stuck',
    BlockKind.rest => 'step away for a few minutes',
  };
}

class _Tool {
  const _Tool({
    required this.path,
    required this.icon,
    required this.title,
    required this.description,
    required this.status,
  });

  final String path;
  final IconData icon;
  final String title;
  final String description;
  final String status;
}

class _ToolTile extends StatelessWidget {
  const _ToolTile({required this.tool, required this.suggested});

  final _Tool tool;
  final bool suggested;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = AppPalette.of(context);
    final soft = Soft.colors(theme.brightness);
    return Material(
      color: p.raised,
      shape: SoftBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
          color: suggested ? p.spark : Soft.hairline(p.border),
          width: suggested ? 2 : 1,
        ),
        highlight: soft.highlight,
        shade: soft.shade,
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => context.go(tool.path),
        child: Tooltip(
          message: tool.description,
          waitDuration: const Duration(milliseconds: 600),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: p.accentSoft,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(tool.icon, color: p.accent),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              tool.title,
                              style: theme.textTheme.titleSmall,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (suggested) ...[
                            const SizedBox(width: 6),
                            InfoTag(
                              'Suggested',
                              icon: Icons.auto_awesome,
                              iconColor: p.spark,
                              background: p.sparkSoft,
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        tool.status,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: p.subtle,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right, color: p.muted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One block of the session plan: done, the current one, or still to come.
class _StepChip extends StatelessWidget {
  const _StepChip({required this.block, required this.current});

  final StudyBlock block;
  final bool current;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = AppPalette.of(context);
    final done = block.done;
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 5, 10, 5),
      decoration: BoxDecoration(
        color: current ? p.raised : Colors.transparent,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: current ? p.spark : Color.lerp(p.border, p.accent, 0.3)!,
          width: current ? 1.5 : 1,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            done ? Icons.check_circle : block.kind.icon,
            size: 16,
            color: done ? p.done : p.subtle,
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              '${block.title} · ${block.minutes} min',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelMedium?.copyWith(
                color: done ? p.subtle : null,
                decoration: done ? TextDecoration.lineThrough : null,
                fontWeight: current ? FontWeight.w700 : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

String _greeting() {
  final h = DateTime.now().hour;
  if (h < 12) return 'Good morning';
  if (h < 18) return 'Good afternoon';
  return 'Good evening';
}

String _date() {
  const days = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];
  const months = [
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
  final d = DateTime.now();
  return '${days[d.weekday - 1]}, ${d.day} ${months[d.month - 1]}';
}
