"""Same lecture, different file (contracts 3.3 `compare_lecture_ids`, issue #140).

A PPTX and its PDF export, or a re-saved copy, have different bytes but the same text. Before
any AI call the worker compares the new file's text with the course's ready lectures; a match
ends the job as `duplicate` with no AI cost.
"""

import re
import unicodedata

from app.extract import ExtractionResult, SourceKind

# A slide counts as matched when this share of its word triples appears in the other lecture.
SLIDE_MATCH = 0.8
# The new lecture is a duplicate when this share of its real slides (or transcript) matches.
DUPLICATE_SHARE = 0.9
# Slides with fewer words are title / agenda / "Questions?" slides that look alike in every
# lecture of a course; they are ignored.
MIN_WORDS = 8
SHINGLE = 3


def units(extraction: ExtractionResult) -> list[str]:
    """What gets compared: one text per slide (without speaker notes, which a PDF export
    lacks), or the whole transcript for a recording."""
    if extraction.kind == SourceKind.SLIDES:
        return [s.text for s in extraction.slides]
    return [" ".join(seg.text for seg in extraction.segments)]


def _words(text: str) -> list[str]:
    text = unicodedata.normalize("NFKD", text.casefold())
    text = "".join(c for c in text if not unicodedata.combining(c))
    return re.findall(r"\w+", text)


def _shingles(text: str) -> set[tuple[str, ...]]:
    words = _words(text)
    if len(words) < SHINGLE:
        return {tuple(words)} if words else set()
    return {tuple(words[i : i + SHINGLE]) for i in range(len(words) - SHINGLE + 1)}


def match_share(new: list[str], old: list[str], kind: SourceKind) -> float | None:
    """Share of the new lecture found in the old one, or None when there is nothing real to
    compare (only short slides)."""
    if kind != SourceKind.SLIDES:
        mine = _shingles(" ".join(new))
        if len(mine) < MIN_WORDS:
            return None
        theirs = _shingles(" ".join(old))
        return len(mine & theirs) / len(mine)

    real = [_shingles(t) for t in new if len(_words(t)) >= MIN_WORDS]
    if not real:
        return None
    pool = set().union(*(_shingles(t) for t in old)) if old else set()
    matched = sum(len(s & pool) / len(s) >= SLIDE_MATCH for s in real)
    return matched / len(real)


def find_duplicate(new: list[str], kind: SourceKind, candidates: dict) -> object | None:
    """The candidate key (lecture id) whose text holds the new lecture, best match first."""
    best, best_share = None, 0.0
    for key, old in candidates.items():
        share = match_share(new, old, kind)
        if share is not None and share >= DUPLICATE_SHARE and share > best_share:
            best, best_share = key, share
    return best
