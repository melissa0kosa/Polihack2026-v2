import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:study_app/core/fsrs/fsrs_scheduler.dart';
import 'package:study_app/core/models/flashcard.dart';

/// Reference values from py-fsrs, the open-spaced-repetition reference
/// implementation, with the same parameters and fuzzing off
/// (see generate_reference.py).
Map<String, Object?> loadReference() {
  final file = File('test/core/fsrs/reference_values.json');
  return jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
}

const phaseByValue = {
  1: CardPhase.learning,
  2: CardPhase.review,
  3: CardPhase.relearning,
};

final start = DateTime.utc(2026, 1, 5, 9);
var _ids = 0;
String nextId() => 'log-${_ids++}';

void main() {
  final exact = FsrsScheduler(fuzz: false);

  group('matches the py-fsrs reference', () {
    final scenarios = loadReference()['scenarios']! as Map<String, Object?>;
    for (final MapEntry(key: name, value: rows) in scenarios.entries) {
      test(name, () {
        var state = CardState.fresh('card-1', start);
        var now = start;
        for (final (i, raw) in (rows! as List).indexed) {
          final row = raw as Map<String, Object?>;
          now = DateTime.parse(row['at']! as String);
          final outcome = exact.review(
            state,
            ReviewRating.fromValue(row['rating'])!,
            now: now,
            logId: nextId(),
          );
          state = outcome.state;
          final where = '$name step $i';
          expect(state.phase, phaseByValue[row['state']], reason: where);
          expect(state.step, row['step'], reason: where);
          expect(
            state.stability,
            closeTo(row['stability']! as double, 1e-9),
            reason: where,
          );
          expect(
            state.difficulty,
            closeTo(row['difficulty']! as double, 1e-9),
            reason: where,
          );
          expect(
            state.due,
            DateTime.parse(row['due']! as String),
            reason: where,
          );
        }
      });
    }
  });

  test('known difference: same-day Hard (py-fsrs 6.3.2+ never lowers '
      'stability; dart fsrs 2.0.1 still does)', () {
    // py-fsrs 6.3.4 gives 1.1771 for the second "Hard". When this test fails,
    // the package has caught up: regenerate reference_values.json with the
    // newest py-fsrs and delete this test.
    var state = CardState.fresh('c', start);
    state = exact
        .review(state, ReviewRating.hard, now: start, logId: nextId())
        .state;
    expect(state.stability, closeTo(1.1771, 1e-9));
    state = exact
        .review(state, ReviewRating.hard, now: state.due, logId: nextId())
        .state;
    expect(state.stability, closeTo(0.6956716322824089, 1e-9));
  });

  test('first review of a new card fills the contract fields', () {
    final fresh = CardState.fresh('c', start);
    final (:state, :log) = exact.review(
      fresh,
      ReviewRating.good,
      now: start,
      logId: 'L1',
      durationMs: 4200,
    );
    expect(state.cardId, 'c');
    expect(state.phase, CardPhase.learning);
    expect(state.stability, isNotNull);
    expect(state.difficulty, isNotNull);
    expect(state.reps, 1);
    expect(state.lapses, 0);
    expect(state.scheduledDays, 0); // learning steps are minutes
    expect(state.lastReview, start);
    expect(state.due.isAfter(start), isTrue);

    expect(log.id, 'L1');
    expect(log.cardId, 'c');
    expect(log.rating, ReviewRating.good);
    expect(log.stateBefore, CardPhase.fresh);
    expect(log.reviewedAt, start);
    expect(log.durationMs, 4200);
    // Round-trips through the contract JSON the database stores.
    expect(CardState.fromJson(state.toJson()).stability, state.stability);
  });

  test('forgetting a review card counts a lapse, learning cards do not', () {
    var state = CardState.fresh('c', start);
    state = exact
        .review(state, ReviewRating.again, now: start, logId: nextId())
        .state;
    expect(state.lapses, 0);
    // Graduate to review.
    while (state.phase != CardPhase.review) {
      state = exact
          .review(state, ReviewRating.good, now: state.due, logId: nextId())
          .state;
    }
    expect(state.scheduledDays, greaterThan(0));
    final reps = state.reps;
    state = exact
        .review(state, ReviewRating.again, now: state.due, logId: nextId())
        .state;
    expect(state.phase, CardPhase.relearning);
    expect(state.lapses, 1);
    expect(state.reps, reps + 1);
  });

  test('preview: one interval per rating, ordered, stable', () {
    var state = CardState.fresh('c', start);
    for (var i = 0; i < 3; i++) {
      state = exact
          .review(state, ReviewRating.good, now: state.due, logId: nextId())
          .state;
    }
    final fuzzy = FsrsScheduler();
    final a = fuzzy.preview(state, state.due);
    final b = fuzzy.preview(state, state.due);
    expect(a.keys, ReviewRating.values);
    expect(a, b); // no fuzz in previews
    final values = [for (final r in ReviewRating.values) a[r]!];
    for (var i = 1; i < values.length; i++) {
      expect(values[i] >= values[i - 1], isTrue, reason: '$values');
    }
    expect(formatInterval(a[ReviewRating.again]!), endsWith('m'));
    expect(formatInterval(a[ReviewRating.easy]!), isNot(endsWith('m')));
  });

  test('fuzz keeps review intervals close to the exact one', () {
    var state = CardState.fresh('c', start);
    for (var i = 0; i < 4; i++) {
      state = exact
          .review(state, ReviewRating.good, now: state.due, logId: nextId())
          .state;
    }
    final now = state.due;
    final exactDays = exact
        .review(state, ReviewRating.good, now: now, logId: 'x')
        .state
        .scheduledDays;
    final fuzzy = FsrsScheduler();
    for (var i = 0; i < 20; i++) {
      final days = fuzzy
          .review(state, ReviewRating.good, now: now, logId: 'x')
          .state
          .scheduledDays;
      expect((days - exactDays).abs(), lessThanOrEqualTo(exactDays * 0.2 + 1));
    }
  });

  test('local times are converted to UTC', () {
    final local = DateTime(2026, 1, 5, 11);
    final (:state, :log) = exact.review(
      CardState.fresh('c', local),
      ReviewRating.easy,
      now: local,
      logId: 'L',
    );
    expect(log.reviewedAt.isUtc, isTrue);
    expect(state.lastReview, local.toUtc());
  });

  test('a half-written state is treated as never reviewed', () {
    final broken = CardState(
      cardId: 'c',
      phase: CardPhase.review,
      due: start,
      stability: 5,
      lastReview: start.subtract(const Duration(days: 5)),
    );
    final outcome = exact.review(
      broken,
      ReviewRating.good,
      now: start,
      logId: 'L',
    );
    final fromFresh = exact.review(
      CardState.fresh('c', start),
      ReviewRating.good,
      now: start,
      logId: 'L',
    );
    expect(outcome.state.stability, fromFresh.state.stability);
    expect(outcome.state.phase, CardPhase.learning);
  });

  test('retrievability: null before the first review, then decays', () {
    final fresh = CardState.fresh('c', start);
    expect(exact.retrievability(fresh, start), isNull);
    var state = fresh;
    while (state.phase != CardPhase.review) {
      state = exact
          .review(state, ReviewRating.good, now: state.due, logId: nextId())
          .state;
    }
    final atDue = exact.retrievability(state, state.due)!;
    final later = exact.retrievability(
      state,
      state.due.add(const Duration(days: 30)),
    )!;
    expect(atDue, closeTo(0.9, 0.05)); // desired retention
    expect(later, lessThan(atDue));
  });

  test('formatInterval', () {
    expect(formatInterval(const Duration(seconds: 20)), '1m');
    expect(formatInterval(const Duration(minutes: 10)), '10m');
    expect(formatInterval(const Duration(hours: 5)), '5h');
    expect(formatInterval(const Duration(days: 4)), '4d');
    expect(formatInterval(const Duration(days: 75)), '3mo');
    expect(formatInterval(const Duration(days: 365)), '1y');
    expect(formatInterval(const Duration(days: 550)), '1.5y');
  });
}
