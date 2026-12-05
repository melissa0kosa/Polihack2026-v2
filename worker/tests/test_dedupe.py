from app.dedupe import find_duplicate, match_share
from app.extract import SourceKind

S = SourceKind.SLIDES
REAL = [
    "A binary heap is a complete binary tree where every parent is at most its children",
    "Insert appends the new key at the last leaf and sifts it up while it is smaller",
    "Extract min swaps the root with the last leaf then sifts the new root down",
]


def test_title_and_questions_slides_are_ignored():
    new = ["Curs 3", *REAL, "Questions?"]
    old = ["Lecture 3 - Heaps", *REAL, "Thank you!"]
    assert match_share(new, old, S) == 1.0


def test_case_accents_and_punctuation_do_not_matter():
    new = [t.upper().replace(" ", "  ") + "!" for t in REAL]
    assert match_share(new, REAL, S) == 1.0
    assert (
        match_share(
            ["Matricea este inversabilă dacă determinantul nu este zero deloc acum"],
            ["matricea este inversabila daca determinantul nu este zero deloc acum"],
            S,
        )
        == 1.0
    )


def test_one_changed_slide_in_ten_is_not_enough_below_90():
    old = [f"{t} part {i}" for i in range(5) for t in REAL[:2]]  # 10 slides
    new = (
        old[:8] + ["Completely different content about hash tables and buckets and collisions"] * 2
    )
    assert match_share(new, old, S) == 0.8
    assert find_duplicate(new, S, {"x": old}) is None
    assert find_duplicate(old[:9] + new[9:], S, {"x": old}) == "x"


def test_only_short_slides_compare_nothing():
    assert match_share(["Curs 1", "Agenda", "Questions?"], ["Curs 1"], S) is None
    assert find_duplicate(["Curs 1"], S, {"x": ["Curs 1"]}) is None


def test_best_candidate_wins_and_recordings_compare_whole_transcript():
    assert find_duplicate(REAL, S, {"partial": REAL[:2], "full": REAL}) == "full"
    talk = [" ".join(REAL)]
    rec = SourceKind.RECORDING
    assert match_share(talk, [" ".join(REAL) + " and some extra words at the end"], rec) == 1.0
    unrelated = ["unrelated words entirely about networking and routing tables"]
    assert match_share(talk, unrelated, rec) == 0.0
