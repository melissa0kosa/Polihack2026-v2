import 'package:flutter/services.dart';

import '../../core/db/task_time_tracker.dart';
import '../study_plan/widgets/study_time_scope.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/fsrs/fsrs_scheduler.dart';
import '../../core/models/flashcard.dart';
import '../courses/widgets/state_views.dart';
import '../quiz/data/quiz_session.dart' show newUuid;
import 'data/flashcards_providers.dart';
import 'data/flashcards_repository.dart';
import 'data/review_session.dart';
import 'widgets/flashcard_view.dart';
import 'widgets/rating_buttons.dart';
import 'widgets/review_summary_view.dart';
import '../shell/info_tag.dart';

/// Number row and numpad keys for each rating.
const _ratingKeys = [
  (ReviewRating.again, [LogicalKeyboardKey.digit1, LogicalKeyboardKey.numpad1]),
  (ReviewRating.hard, [LogicalKeyboardKey.digit2, LogicalKeyboardKey.numpad2]),
  (ReviewRating.good, [LogicalKeyboardKey.digit3, LogicalKeyboardKey.numpad3]),
  (ReviewRating.easy, [LogicalKeyboardKey.digit4, LogicalKeyboardKey.numpad4]),
];

/// Reviews the course's due flashcards: Space flips, 1–4 rates. Each rating
/// goes through the FSRS scheduler (#15) and is saved locally, so it works
/// offline.
class FlashcardReviewScreen extends ConsumerStatefulWidget {
  const FlashcardReviewScreen({super.key, required this.courseId});

  final String courseId;

  @override
  ConsumerState<FlashcardReviewScreen> createState() =>
      _FlashcardReviewScreenState();
}

class _FlashcardReviewScreenState extends ConsumerState<FlashcardReviewScreen> {
  final _focus = FocusNode(debugLabel: 'review');
  final _stopwatch = Stopwatch();
  ReviewSession? _session;
  DateTime? _finishedAt;
  bool _saving = false;

  DateTime _now() => ref.read(flashcardsClockProvider)();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  /// The queue is picked once, so saves and sync do not reshuffle it.
  ReviewSession? _sessionFor(List<ScheduledCard> cards) {
    if (_session == null) {
      final now = _now();
      final due = dueCards(cards, now);
      if (due.isEmpty) return null;
      _session = ReviewSession(due, startedAt: now);
      _finishedAt = null;
      _stopwatch
        ..reset()
        ..start();
    }
    return _session;
  }

  void _flip() {
    final session = _session;
    if (session == null || session.isDone || session.flipped) return;
    setState(session.flip);
    _focus.requestFocus();
  }

  Future<void> _rate(ReviewRating rating) async {
    final session = _session;
    final card = session?.current;
    if (session == null || card == null || !session.flipped || _saving) return;
    final now = _now();
    final outcome = ref
        .read(fsrsSchedulerProvider)
        .review(
          card.stateOr(now),
          rating,
          now: now,
          logId: newUuid(ref.read(flashcardsRandomProvider)),
          durationMs: _stopwatch.elapsedMilliseconds,
        );
    setState(() => _saving = true);
    try {
      await ref
          .read(flashcardsRepositoryProvider)
          .saveReview(state: outcome.state, log: outcome.log);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Could not save this review. Rate it again.'),
          ),
        );
      return;
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
      session.apply(outcome, now: now);
      if (session.isDone) _finishedAt = _now();
    });
    _stopwatch
      ..reset()
      ..start();
    _focus.requestFocus();
  }

  void _restart() {
    setState(() => _session = null);
    _focus.requestFocus();
  }

  void _done() {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/courses/${Uri.encodeComponent(widget.courseId)}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final cards = ref.watch(courseCardsProvider(widget.courseId));
    final session = _session;
    final finishedAt = _finishedAt;

    final Widget body;
    if (session != null && session.isDone && finishedAt != null) {
      final latest = cards.value ?? const <ScheduledCard>[];
      body = ReviewSummaryView(
        session: session,
        finishedAt: finishedAt,
        nextDue: nextDue(latest, finishedAt),
        moreDue: dueCards(latest, finishedAt).length,
        onContinue: _restart,
        onDone: _done,
      );
    } else {
      body = switch (cards) {
        AsyncData(value: final list) => switch (_sessionFor(list)) {
          final s? => StudyTimeScope(
            activity: StudyActivity.flashcards,
            courseId: widget.courseId,
            child: _reviewing(s),
          ),
          null => _nothingDue(list),
        },
        AsyncError() => ErrorView(
          what: 'the flashcards',
          onRetry: () => ref.invalidate(courseCardsProvider(widget.courseId)),
        ),
        _ => const LoadingView(),
      };
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Review cards')),
      body: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.space): _flip,
          const SingleActivator(LogicalKeyboardKey.enter): _flip,
          for (final (rating, keys) in _ratingKeys)
            for (final key in keys) SingleActivator(key): () => _rate(rating),
        },
        child: Focus(focusNode: _focus, autofocus: true, child: body),
      ),
    );
  }

  Widget _nothingDue(List<ScheduledCard> cards) {
    if (!cards.any((c) => c.card.isReviewable)) {
      return MessageView(
        icon: Icons.style_outlined,
        title: 'No flashcards yet',
        message:
            'Flashcards are made together with the notes and appear once '
            'lectures in this course are processed.',
        actionLabel: 'Back',
        onAction: _done,
      );
    }
    final now = _now();
    final next = nextDue(cards, now);
    return MessageView(
      icon: Icons.check_circle_outline,
      title: 'All caught up',
      message: next == null
          ? 'No cards are due right now.'
          : 'The next card is due in ${formatInterval(next.difference(now))}.',
      actionLabel: 'Back',
      onAction: _done,
    );
  }

  Widget _reviewing(ReviewSession session) {
    final card = session.current!;
    final theme = Theme.of(context);
    final intervals = session.flipped
        ? ref.read(fsrsSchedulerProvider).preview(card.stateOr(_now()), _now())
        : const <ReviewRating, Duration>{};
    return MaxWidth(
      width: 760,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                if (card.isNew)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: const InfoTag('New'),
                  ),
                Text(
                  '${session.remaining} left',
                  style: theme.textTheme.labelLarge,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Space: show answer · 1–4: rate',
                    style: theme.textTheme.bodySmall,
                    textAlign: TextAlign.end,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            LinearProgressIndicator(
              value: session.total == 0
                  ? 0
                  : session.finishedCards / session.total,
            ),
            const SizedBox(height: 12),
            Expanded(
              child: FlashcardView(
                key: ValueKey('card-${session.reviews}'),
                card: card.card,
                flipped: session.flipped,
                onFlip: _flip,
              ),
            ),
            const SizedBox(height: 12),
            if (session.flipped)
              RatingButtons(
                intervals: intervals,
                onRate: _rate,
                enabled: !_saving,
              )
            else
              FilledButton(
                onPressed: _flip,
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                ),
                child: const Text('Show answer'),
              ),
          ],
        ),
      ),
    );
  }
}
