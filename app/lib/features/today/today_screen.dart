import 'package:material_ui/material_ui.dart';

import '../flashcards/data/demo_flashcards.dart';
import '../notes/data/demo_notes.dart';
import '../quiz/data/demo_quiz.dart';
import 'widgets/flashcard_deck.dart';
import 'widgets/quick_quiz.dart';
import 'widgets/schedule_builder.dart';
import 'widgets/summary_notes_card.dart';

const _lecture = 'demo-ads-0';
const _course = 'demo-ads';

/// Home dashboard: plan the time you have, then notes, cards and a quiz.
///
/// Design playground: the study content comes from the built-in sample
/// lecture, not the local database.
class TodayScreen extends StatelessWidget {
  const TodayScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final note = demoNote(_lecture);
    final cards = demoCards(_lecture, _course).take(8).toList();
    final questions = demoQuestions(
      lectureId: _lecture,
      courseId: _course,
    ).take(4).toList();

    const schedule = ScheduleBuilder();
    final deck = FlashcardDeck(cards: cards);
    final notes = SummaryNotesCard(note: note, title: 'Binary heaps');
    final quiz = QuickQuiz(questions: questions);
    const gap = SizedBox(height: 20, width: 20);

    return Scaffold(
      appBar: AppBar(title: const Text('Today')),
      body: LayoutBuilder(
        builder: (context, c) {
          final wide = c.maxWidth >= 980;
          return SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(wide ? 32 : 16, 8, wide ? 32 : 16, 32),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1240),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(_greeting(), style: theme.textTheme.headlineMedium),
                    const SizedBox(height: 4),
                    Text(
                      '${_date()} · Pick how long you have and start.',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 24),
                    if (wide) ...[
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Expanded(flex: 5, child: schedule),
                          gap,
                          Expanded(flex: 6, child: deck),
                        ],
                      ),
                      gap,
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(flex: 6, child: notes),
                          gap,
                          Expanded(flex: 5, child: quiz),
                        ],
                      ),
                    ] else ...[
                      schedule,
                      gap,
                      deck,
                      gap,
                      notes,
                      gap,
                      quiz,
                    ],
                  ],
                ),
              ),
            ),
          );
        },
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
