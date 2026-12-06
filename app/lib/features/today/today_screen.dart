import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../courses/widgets/state_views.dart';
import 'data/today_content.dart';
import 'data/today_session.dart';
import 'widgets/exam_countdown.dart';
import 'widgets/progress_charts.dart';
import 'widgets/section_card.dart';
import 'widgets/update_banner.dart';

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

    return Scaffold(
      appBar: AppBar(title: const Text('Today')),
      body: SingleChildScrollView(
        child: MaxWidth(
          width: 880,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(_greeting(), style: theme.textTheme.headlineMedium),
                const SizedBox(height: 4),
                Text(_date(), style: theme.textTheme.bodySmall),
                const SizedBox(height: 20),
                const UpdateBanner(),
                _UpNext(session: session),
                const SizedBox(height: 28),
                const ExamCountdown(),
                Text('Your progress', style: theme.textTheme.labelMedium),
                const SizedBox(height: 10),
                const ProgressCharts(),
                const SizedBox(height: 28),
                Text('Tools', style: theme.textTheme.labelMedium),
                const SizedBox(height: 10),
                LayoutBuilder(
                  builder: (context, c) {
                    final columns = c.maxWidth >= 560 ? 2 : 1;
                    const gap = 12.0;
                    final width = (c.maxWidth - gap * (columns - 1)) / columns;
                    return Wrap(
                      spacing: gap,
                      runSpacing: gap,
                      children: [
                        for (final t in tools)
                          SizedBox(
                            width: width,
                            child: _ToolTile(
                              tool: t,
                              suggested: t.path == nextPath,
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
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
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: p.accentSoft,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Color.lerp(p.border, p.accent, 0.4)!),
      ),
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
                  style: theme.textTheme.labelSmall?.copyWith(color: p.accent),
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
                color: p.accent,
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
                      value: planned == 0 ? 0 : session.doneMinutes / planned,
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
    return Material(
      color: p.raised,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
          color: suggested ? p.accent : p.border,
          width: suggested ? 2 : 1,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => context.go(tool.path),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: p.accentSoft,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(tool.icon, color: p.accent),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            tool.title,
                            style: theme.textTheme.titleMedium,
                          ),
                        ),
                        if (suggested) ...[
                          const SizedBox(width: 8),
                          const SoftTag('Suggested'),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(tool.description, style: theme.textTheme.bodySmall),
                    const SizedBox(height: 8),
                    Text(
                      tool.status,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: p.subtle,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right, color: p.muted),
            ],
          ),
        ),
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
