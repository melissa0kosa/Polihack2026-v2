"""Reference values from py-fsrs (open-spaced-repetition) for the Dart FSRS tests (#15).

Usage: pip install fsrs==6.3.1, then: python generate_reference.py > reference_values_raw.json
(reference_values.json wraps that output in {"_source": ..., "scenarios": ...}).
"""
import json, sys
from datetime import datetime, timedelta, timezone
from fsrs import Card, Rating, Scheduler, State

DART_DEFAULTS = (0.2172, 1.1771, 3.2602, 16.1507, 7.0114, 0.57, 2.0966, 0.0069, 1.5261, 0.112,
                 1.0178, 1.849, 0.1133, 0.3127, 2.2934, 0.2191, 3.0004, 0.7536, 0.3332, 0.1437, 0.2)
sched = Scheduler(parameters=DART_DEFAULTS, enable_fuzzing=False)
START = datetime(2026, 1, 5, 9, 0, tzinfo=timezone.utc)

# (rating, when) — when: "due" = review exactly at due, or ("+", hours) after the previous review
SCENARIOS = {
    "all_good": [(3, "due")] * 8,
    "again_then_recover": [(1, "due"), (1, "due"), (3, "due"), (3, "due"), (3, "due"), (4, "due"), (3, "due")],
    "easy_start": [(4, "due"), (2, "due"), (3, "due"), (3, "due")],
    "lapse_and_relearn": [(3, "due"), (3, "due"), (3, "due"), (1, "due"), (3, "due"), (3, "due"), (2, "due")],
    "late_and_early": [(3, "due"), (3, "due"), (3, ("+", 24 * 9)), (3, ("+", 2)), (1, ("+", 24 * 30)), (3, "due")],
    "hard_only": [(2, "due")] * 6,
}

def iso(d): return d.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.%f")[:-3] + "Z"

out = {}
for name, steps in SCENARIOS.items():
    card, now, rows = Card(due=START), START, []
    for rating, when in steps:
        if when == "due":
            now = card.due
        else:
            now = now + timedelta(hours=when[1])
        card, _ = sched.review_card(card, Rating(rating), review_datetime=now)
        rows.append({"rating": rating, "at": iso(now), "state": card.state.value, "step": card.step,
                     "stability": card.stability, "difficulty": card.difficulty, "due": iso(card.due)})
    out[name] = rows
json.dump(out, sys.stdout, indent=1)
