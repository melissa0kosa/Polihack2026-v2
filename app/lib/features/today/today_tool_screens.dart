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

class TodaySummaryScreen extends ConsumerWidget {
  const TodaySummaryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final read = ref.watch(todaySessionProvider.select((s) => s.notesRead));
    return _ToolPage(
      title: 'Lecture summary',
      footer: Align(
        alignment: Alignment.centerRight,
        child: read
            ? const Chip(
                avatar: Icon(Icons.check, size: 18),
                label: Text('Marked as read'),
              )
            : FilledButton.icon(
                onPressed: () {
                  ref.read(todaySessionProvider.notifier).markNotesRead();
                  context.go('/today');
                },
                icon: const Icon(Icons.check),
                label: const Text('Mark as read'),
              ),
      ),
      child: SummaryNotesCard(
        note: TodayContent.note,
        title: TodayContent.lectureTitle,
      ),
    );
  }
}

class TodayFlashcardsScreen extends StatelessWidget {
  const TodayFlashcardsScreen({super.key});

  @override
  Widget build(BuildContext context) => _ToolPage(
    title: 'Flashcards',
    child: FlashcardDeck(cards: TodayContent.cards),
  );
}

class TodayQuizScreen extends StatelessWidget {
  const TodayQuizScreen({super.key});

  @override
  Widget build(BuildContext context) => _ToolPage(
    title: 'Quick quiz',
    child: QuickQuiz(questions: TodayContent.questions),
  );
}
