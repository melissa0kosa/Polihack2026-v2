"""Citations from Claude drafts -> contract `Citation`s that point into the lecture.

Shared by notes (#20) and flashcards/quiz (#21): slide numbers must exist, transcript
times are snapped to the line they fall in, and anything outside the lecture is dropped.
"""

from uuid import UUID

from pydantic import BaseModel, Field

from app.extract import ExtractionResult, SourceKind
from app.models import Citation


class DraftCitation(BaseModel):
    slide: int | None = Field(description="1-based slide number, or null for transcripts")
    start_sec: float | None = Field(description="Start time in seconds, or null for slides")
    end_sec: float | None = Field(description="End time in seconds, or null for slides")
    quote: str | None = Field(description="Short verbatim excerpt from the source, max 200 chars")


def clean_citation(
    draft: DraftCitation, extraction: ExtractionResult, lecture_id: UUID
) -> Citation | None:
    """Keep a citation only if it points into this lecture; snap times to transcript lines."""
    quote = (draft.quote or "").strip()[:200] or None

    if extraction.kind == SourceKind.SLIDES:
        if draft.slide is None or not 1 <= draft.slide <= len(extraction.slides):
            return None
        return Citation(lecture_id=lecture_id, slide=draft.slide, quote=quote)

    if draft.start_sec is None or not extraction.segments:
        return None
    segment = segment_at(extraction, draft.start_sec)
    if segment is None:
        return None
    end = (
        draft.end_sec if draft.end_sec is not None and draft.end_sec >= segment.start_sec else None
    )
    end = min(end, extraction.segments[-1].end_sec) if end is not None else segment.end_sec
    return Citation(lecture_id=lecture_id, start_sec=segment.start_sec, end_sec=end, quote=quote)


def segment_at(extraction: ExtractionResult, t: float):
    """The transcript segment containing `t`, or the nearest one within 5 seconds."""
    best, best_distance = None, 5.0
    for segment in extraction.segments:
        if segment.start_sec <= t <= segment.end_sec:
            return segment
        distance = min(abs(t - segment.start_sec), abs(t - segment.end_sec))
        if distance <= best_distance:
            best, best_distance = segment, distance
    return best


def start_citation(extraction: ExtractionResult, lecture_id: UUID) -> Citation:
    if extraction.kind == SourceKind.SLIDES:
        return Citation(lecture_id=lecture_id, slide=1)
    first = extraction.segments[0]
    return Citation(lecture_id=lecture_id, start_sec=first.start_sec, end_sec=first.end_sec)


def clean_citations(
    drafts: list[DraftCitation], extraction: ExtractionResult, lecture_id: UUID
) -> list[Citation]:
    return [c for d in drafts if (c := clean_citation(d, extraction, lecture_id))]
