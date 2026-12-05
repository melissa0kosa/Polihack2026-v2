import 'activity.dart';
import 'planner.dart';

/// `dropped` reason: no exam topics in the lecture's note (contracts §2.11, v10).
const droppedLowYield = 'low_yield';

/// `dropped` reason: quiz score 0.85+ and no lapses (contracts §2.11, v10).
const droppedStrong = 'strong';

/// What triage knows about one lecture beyond [PlannerLecture].
class TriageFacts {
  const TriageFacts({
    this.strength = LectureStrength.normal,
    this.hasExamTopics = true,
  });

  /// From quiz scores and lapses ([lectureStrength]), whether or not the plan adapts.
  final LectureStrength strength;

  /// False only when the lecture has a note and the note lists no exam topics. A lecture
  /// without a note yet counts as having them (it is not dropped as `low_yield`).
  final bool hasExamTopics;
}

/// A plan after triage, with the `dropped` reason codes in the order they were dropped.
typedef TriagedPlan = ({GeneratedPlan plan, List<PlanAdjustment> dropped});

/// Generates the plan and, when it has an end date and the work doesn't fit, drops lectures
/// one at a time until it fits (contracts §2.11 "Triage", v10, issue #179 / #264):
///
/// 1. `strong` lectures without exam topics,
/// 2. other lectures without exam topics (`low_yield`),
/// 3. `strong` lectures with exam topics.
///
/// Within a group: the highest quiz score first, then course order, then id. Weak, [pinned]
/// and already learned lectures are never dropped. If it still doesn't fit with every
/// candidate dropped, the plan says `fits = false` and the drops stay.
TriagedPlan generateWithTriage(
  PlannerInput input, {
  Map<String, TriageFacts> facts = const {},
  Set<String> pinned = const {},
}) {
  var plan = generatePlan(input);
  if (plan.fits || !input.hasEndDate) return (plan: plan, dropped: const []);

  int group(PlannerLecture l) {
    final f = facts[l.id] ?? const TriageFacts();
    final strong = f.strength == LectureStrength.strong;
    if (strong && !f.hasExamTopics) return 0;
    if (!f.hasExamTopics) return 1;
    return strong ? 2 : 3;
  }

  final candidates =
      [
        for (final l in input.lectures)
          if (!pinned.contains(l.id) &&
              l.remainingMinutes > 0 &&
              (facts[l.id]?.strength ?? LectureStrength.normal) !=
                  LectureStrength.weak &&
              group(l) < 3)
            l,
      ]..sort((a, b) {
        final byGroup = group(a).compareTo(group(b));
        if (byGroup != 0) return byGroup;
        final byScore = (b.quizScore ?? -1).compareTo(a.quizScore ?? -1);
        if (byScore != 0) return byScore;
        final byOrder = a.orderIndex.compareTo(b.orderIndex);
        return byOrder != 0 ? byOrder : a.id.compareTo(b.id);
      });
  if (candidates.isEmpty) return (plan: plan, dropped: const []);

  final out = <String>{};
  final dropped = <PlanAdjustment>[];
  for (final l in candidates) {
    out.add(l.id);
    dropped.add(
      PlanAdjustment.dropped(
        l.id,
        group(l) == 1 ? droppedLowYield : droppedStrong,
      ),
    );
    plan = generatePlan(
      input.withLectures([
        for (final x in input.lectures)
          if (!out.contains(x.id)) x,
      ]),
    );
    if (plan.fits) break;
  }
  return (plan: plan, dropped: dropped);
}
