import 'package:material_ui/material_ui.dart';

import '../../../core/fsrs/fsrs_scheduler.dart';
import '../../../core/models/flashcard.dart';

/// Again / Hard / Good / Easy with when the card would come back, and the
/// keyboard shortcut (1–4) in the tooltip.
class RatingButtons extends StatelessWidget {
  const RatingButtons({
    super.key,
    required this.intervals,
    required this.onRate,
    this.enabled = true,
  });

  final Map<ReviewRating, Duration> intervals;
  final ValueChanged<ReviewRating> onRate;
  final bool enabled;

  static String label(ReviewRating rating) => switch (rating) {
    ReviewRating.again => 'Again',
    ReviewRating.hard => 'Hard',
    ReviewRating.good => 'Good',
    ReviewRating.easy => 'Easy',
  };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        for (final rating in ReviewRating.values) ...[
          if (rating != ReviewRating.again) const SizedBox(width: 8),
          Expanded(
            child: Tooltip(
              message: 'Press ${rating.value}',
              child: OutlinedButton(
                key: ValueKey('rate-${rating.name}'),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  foregroundColor: rating == ReviewRating.again
                      ? scheme.error
                      : null,
                ),
                onPressed: enabled ? () => onRate(rating) : null,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(label(rating)),
                    if (intervals[rating] case final interval?)
                      Text(
                        formatInterval(interval),
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}
