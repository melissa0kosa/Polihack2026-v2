import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../courses/widgets/state_views.dart';
import 'data/today_content.dart';
import 'data/today_session.dart';
import 'widgets/flashcard_deck.dart';
import 'widgets/quick_quiz.dart';
import 'widgets/schedule_builder.dart';
import 'widgets/summary_notes_card.dart';
import '../shell/info_tag.dart';

/// One Today tool on its own page, with a way back to the menu.
class _ToolPage extends StatelessWidget {
  const _ToolPage({required this.title, required this.child, this.footer});

  final String title;
  final Widget child;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        leading: BackButton(
          onPressed: () =>
              context.canPop() ? context.pop() : context.go('/today'),
        ),
      ),
      body: SingleChildScrollView(
        child: MaxWidth(
          width: 760,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                child,
                if (footer != null) ...[const SizedBox(height: 16), footer!],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class TodayPlanScreen extends StatelessWidget {
  const TodayPlanScreen({super.key});

  @override
  Widget build(BuildContext context) =>
      const _ToolPage(title: 'Plan your session', child: ScheduleBuilder());
}

/// Shows [tool] with Today's content, or a loading, error or empty state (#330).
class _WithContent extends ConsumerWidget {
  const _WithContent({required this.empty, required this.tool});

  /// The empty-state title when the lecture lacks this tool's content.
  final String empty;

  /// The tool for [content], or null when the lecture has nothing for it.
  final Widget? Function(TodayContent content) tool;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final content = ref.watch(todayContentProvider);
    final today = content.value;
    if (today == null) {
      if (content.hasError) {
        return ErrorView(
          what: "today's lecture",
          onRetry: () => ref.invalidate(todayContentProvider),
        );
      }
      if (content.isLoading) {
        return const Padding(padding: EdgeInsets.all(48), child: LoadingView());
      }
      return const MessageView(
        icon: Icons.school_outlined,
        title: 'No lecture ready yet',
        message:
            'Add a course folder or Moodle in Sources. Once a lecture is '
            'processed, it shows up here.',
      );
    }
    return tool(today) ??
        MessageView(
          icon: Icons.hourglass_empty,
          title: empty,
          message: '"${today.lectureTitle}" has none on this device yet.',
        );
  }
}

class TodaySummaryScreen extends ConsumerWidget {
  const TodaySummaryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final read = ref.watch(todaySessionProvider.select((s) => s.notesRead));
    final hasNote = ref.watch(
      todayContentProvider.select((c) => c.value?.note != null),
    );
    return _ToolPage(
      title: 'Lecture summary',
      footer: !hasNote
          ? null
          : Align(
              alignment: Alignment.centerRight,
              child: read
                  ? const InfoTag('Marked as read', icon: Icons.check)
                  : FilledButton.icon(
                      onPressed: () {
                        ref.read(todaySessionProvider.notifier).markNotesRead();
                        context.go('/today');
                      },
                      icon: const Icon(Icons.check),
                      label: const Text('Mark as read'),
                    ),
            ),
      child: _WithContent(
        empty: 'No summary yet',
        tool: (c) => switch (c.note) {
          final note? => SummaryNotesCard(note: note, title: c.lectureTitle),
          null => null,
        },
      ),
    );
  }
}

class TodayFlashcardsScreen extends StatelessWidget {
  const TodayFlashcardsScreen({super.key});

  @override
  Widget build(BuildContext context) => _ToolPage(
    title: 'Flashcards',
    child: _WithContent(
      empty: 'No cards yet',
      tool: (c) => c.cards.isEmpty
          ? null
          : FlashcardDeck(key: ValueKey(c.lecture.id), cards: c.cards),
    ),
  );
}

class TodayQuizScreen extends StatelessWidget {
  const TodayQuizScreen({super.key});

  @override
  Widget build(BuildContext context) => _ToolPage(
    title: 'Quick quiz',
    child: _WithContent(
      empty: 'No questions yet',
      tool: (c) => c.questions.isEmpty
          ? null
          : QuickQuiz(key: ValueKey(c.lecture.id), questions: c.questions),
    ),
  );
}
