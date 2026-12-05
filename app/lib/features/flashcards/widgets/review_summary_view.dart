import 'package:material_ui/material_ui.dart';

import '../../../core/fsrs/fsrs_scheduler.dart';
import '../../../core/models/flashcard.dart';
import '../data/review_session.dart';
import 'rating_buttons.dart';

/// End of a session: what was reviewed, how it went and when to come back.
class ReviewSummaryView extends StatelessWidget {
  const ReviewSummaryView({
    super.key,
    required this.session,
    required this.finishedAt,
    required this.nextDue,
    required this.moreDue,
    required this.onContinue,
    required this.onDone,
  });

  final ReviewSession session;
  final DateTime finishedAt;
  final DateTime? nextDue;

  /// Cards that became reviewable meanwhile (e.g. new cards beyond the
  /// session limit).
  final int moreDue;
  final VoidCallback onContinue;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final minutes = finishedAt.difference(session.startedAt).inMinutes;
    final cards = session.finishedCards;
    final next = nextDue;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.check_circle_outline,
                size: 56,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(height: 12),
              Text('Session complete', style: theme.textTheme.headlineSmall),
              const SizedBox(height: 8),
              Text(
                '${cards == 1 ? '1 card' : '$cards cards'} · '
                '${session.reviews == 1 ? '1 review' : '${session.reviews} reviews'} · '
                '${minutes < 1 ? 'under a minute' : '$minutes min'}',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 20),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  for (final rating in ReviewRating.values)
                    Chip(
                      label: Text(
                        '${RatingButtons.label(rating)} '
                        '${session.ratingCounts[rating]}',
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 20),
              Text(
                next == null
                    ? 'No reviews scheduled yet.'
                    : 'Next review in ${formatInterval(next.difference(finishedAt))}.',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 24),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  if (moreDue > 0)
                    OutlinedButton(
                      onPressed: onContinue,
                      child: Text('Keep going ($moreDue more)'),
                    ),
                  FilledButton(onPressed: onDone, child: const Text('Done')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
