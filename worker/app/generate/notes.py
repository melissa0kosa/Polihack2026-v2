"""Lecture -> structured study notes with citations (docs/contracts.md 2.5)."""

import logging
from dataclasses import dataclass
from datetime import UTC, datetime
from pathlib import Path
from uuid import UUID, uuid4

import anthropic
from pydantic import BaseModel, Field

from app.config import settings
from app.extract import ExtractionResult, SourceKind
from app.generate.claude import GenerationError, default_client, parse
from app.generate.source import describe_source, source_blocks
from app.models import (
    Citation,
    ExamTopic,
    GlossaryEntry,
    KeyConcept,
    Note,
    NoteBullet,
    NoteContent,
    NoteSection,
    NoteSummary,
)

log = logging.getLogger(__name__)

NOTES_PROMPT = (Path(__file__).parent / "prompts" / "notes.txt").read_text(encoding="utf-8")

# --- what Claude returns (no ids, no lecture_id: the code adds those) ---------------------


class DraftCitation(BaseModel):
    slide: int | None = Field(description="1-based slide number, or null for transcripts")
    start_sec: float | None = Field(description="Start time in seconds, or null for slides")
    end_sec: float | None = Field(description="End time in seconds, or null for slides")
    quote: str | None = Field(description="Short verbatim excerpt from the source, max 200 chars")


class DraftBullet(BaseModel):
    text: str
    citations: list[DraftCitation]


class DraftSection(BaseModel):
    heading: str
    bullets: list[DraftBullet]


class DraftConcept(BaseModel):
    term: str
    explanation: str
    example: str | None
    citations: list[DraftCitation]


class DraftGlossaryEntry(BaseModel):
    term: str
    definition: str
    original_term: str | None = Field(
        description="The term in the lecture's own language if it differs, else null"
    )
    citations: list[DraftCitation]


class DraftExamTopic(BaseModel):
    topic: str
    why: str
    citations: list[DraftCitation]


class DraftNotes(BaseModel):
    suggested_title: str
    summary: str
    summary_citations: list[DraftCitation]
    sections: list[DraftSection]
    key_concepts: list[DraftConcept]
    glossary: list[DraftGlossaryEntry]
    exam_topics: list[DraftExamTopic]


class BulletCheck(BaseModel):
    id: str
    supported: bool


class VerificationResult(BaseModel):
    checks: list[BulletCheck]


# --- public API ---------------------------------------------------------------------------


@dataclass
class NotesResult:
    note: Note
    suggested_title: str
    dropped_items: int  # items removed because none of their citations pointed into the source


def generate_notes(
    extraction: ExtractionResult,
    lecture_id: UUID,
    output_language: str,
    client: anthropic.Anthropic | None = None,
) -> NotesResult:
    client = client or default_client()
    blocks = source_blocks(extraction)

    draft, served_by = parse(
        client,
        model=settings.notes_model,
        effort=settings.notes_effort,
        content=[*blocks, {"type": "text", "text": _notes_task(extraction, output_language)}],
        output=DraftNotes,
    )

    content, dropped = _to_contract(draft, extraction, lecture_id)
    if not content.sections:
        raise GenerationError("Claude produced no notes that could be traced back to the lecture.")
    if dropped:
        log.warning("Dropped %d note items without a valid citation", dropped)

    if settings.verify_notes:
        _verify(client, blocks, content)

    bullets = [b for s in content.sections for b in s.bullets]
    note = Note(
        id=uuid4(),
        lecture_id=lecture_id,
        language=output_language,
        content=content,
        verified=bool(bullets) and all(b.verified for b in bullets),
        model=served_by,
        generated_at=datetime.now(UTC),
    )
    return NotesResult(
        note=note, suggested_title=draft.suggested_title.strip(), dropped_items=dropped
    )


# --- prompt -------------------------------------------------------------------------------


def _notes_task(extraction: ExtractionResult, output_language: str) -> str:
    return NOTES_PROMPT.format(
        source_description=describe_source(extraction), output_language=output_language
    ).strip()


# --- conversion and citation checks -------------------------------------------------------


def _to_contract(
    draft: DraftNotes, extraction: ExtractionResult, lecture_id: UUID
) -> tuple[NoteContent, int]:
    dropped = 0

    def cite(drafts: list[DraftCitation]) -> list[Citation]:
        return [c for d in drafts if (c := _clean_citation(d, extraction, lecture_id))]

    def keep(citations: list[Citation]) -> bool:
        nonlocal dropped
        if citations:
            return True
        dropped += 1
        return False

    sections = []
    for s_index, draft_section in enumerate(draft.sections, start=1):
        bullets = []
        for draft_bullet in draft_section.bullets:
            citations = cite(draft_bullet.citations)
            if keep(citations) and draft_bullet.text.strip():
                bullets.append(
                    NoteBullet(
                        id=f"s{s_index}b{len(bullets) + 1}",
                        text=draft_bullet.text.strip(),
                        citations=citations,
                    )
                )
        if bullets:
            sections.append(
                NoteSection(
                    id=f"s{s_index}", heading=draft_section.heading.strip(), bullets=bullets
                )
            )
    # Renumber sections so ids stay consecutive after empty sections were removed.
    for new_index, section in enumerate(sections, start=1):
        section.id = f"s{new_index}"
        for b_index, bullet in enumerate(section.bullets, start=1):
            bullet.id = f"s{new_index}b{b_index}"

    key_concepts = []
    for draft_concept in draft.key_concepts:
        citations = cite(draft_concept.citations)
        if keep(citations):
            key_concepts.append(
                KeyConcept(
                    id=f"k{len(key_concepts) + 1}",
                    term=draft_concept.term.strip(),
                    explanation=draft_concept.explanation.strip(),
                    example=(draft_concept.example or "").strip() or None,
                    citations=citations,
                )
            )

    glossary = []
    for entry in draft.glossary:
        citations = cite(entry.citations)
        if keep(citations):
            original = (entry.original_term or "").strip()
            glossary.append(
                GlossaryEntry(
                    term=entry.term.strip(),
                    definition=entry.definition.strip(),
                    original_term=original if original and original != entry.term.strip() else None,
                    citations=citations,
                )
            )

    exam_topics = []
    for topic in draft.exam_topics:
        citations = cite(topic.citations)
        if keep(citations):
            exam_topics.append(
                ExamTopic(
                    id=f"e{len(exam_topics) + 1}",
                    topic=topic.topic.strip(),
                    why=topic.why.strip(),
                    citations=citations,
                )
            )

    summary_citations = cite(draft.summary_citations)
    if not summary_citations:
        # The summary spans the whole lecture; fall back to its start.
        summary_citations = [_start_citation(extraction, lecture_id)]

    content = NoteContent(
        summary=NoteSummary(text=draft.summary.strip(), citations=summary_citations),
        sections=sections,
        key_concepts=key_concepts,
        glossary=glossary,
        exam_topics=exam_topics,
    )
    return content, dropped


def _clean_citation(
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
    segment = _segment_at(extraction, draft.start_sec)
    if segment is None:
        return None
    end = (
        draft.end_sec if draft.end_sec is not None and draft.end_sec >= segment.start_sec else None
    )
    end = min(end, extraction.segments[-1].end_sec) if end is not None else segment.end_sec
    return Citation(lecture_id=lecture_id, start_sec=segment.start_sec, end_sec=end, quote=quote)


def _segment_at(extraction: ExtractionResult, t: float):
    """The transcript segment containing `t`, or the nearest one within 5 seconds."""
    best, best_distance = None, 5.0
    for segment in extraction.segments:
        if segment.start_sec <= t <= segment.end_sec:
            return segment
        distance = min(abs(t - segment.start_sec), abs(t - segment.end_sec))
        if distance <= best_distance:
            best, best_distance = segment, distance
    return best


def _start_citation(extraction: ExtractionResult, lecture_id: UUID) -> Citation:
    if extraction.kind == SourceKind.SLIDES:
        return Citation(lecture_id=lecture_id, slide=1)
    first = extraction.segments[0]
    return Citation(lecture_id=lecture_id, start_sec=first.start_sec, end_sec=first.end_sec)


# --- faithfulness check -------------------------------------------------------------------


def _verify(client: anthropic.Anthropic, blocks: list[dict], content: NoteContent) -> None:
    """Mark each bullet `verified` if the source supports it. Failure here is not fatal."""
    bullets = {b.id: b for s in content.sections for b in s.bullets}
    listing = "\n".join(f"{bullet_id}: {b.text}" for bullet_id, b in bullets.items())
    task = (
        "Check these study-note bullets against the lecture source above. For each bullet id, "
        "set supported=true only if the source clearly states or directly implies everything "
        "in the bullet; otherwise false. Return one check per id.\n\n" + listing
    )
    try:
        result, _ = parse(
            client,
            model=settings.verify_model,
            effort="low",
            content=[*blocks, {"type": "text", "text": task}],
            output=VerificationResult,
            max_tokens=16000,
        )
    except GenerationError as exc:
        log.warning("Note verification skipped: %s", exc.message)
        return
    for check in result.checks:
        if check.id in bullets:
            bullets[check.id].verified = check.supported
