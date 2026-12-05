"""Lecture -> structured study notes with citations (docs/contracts.md 2.5)."""

import logging
from dataclasses import dataclass
from datetime import UTC, datetime
from pathlib import Path
from uuid import UUID, uuid4

from pydantic import BaseModel, Field

from app import llm
from app.config import settings
from app.extract import ExtractionResult
from app.generate.citations import (
    DraftCitation,
    clean_citations,
    grounded,
    start_citation,
)
from app.generate.source import describe_source, source_blocks
from app.llm import GenerationError, LLMRequest, Task, Text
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

# Escalate to the premium tier when more than this share of note items has no valid citation.
MAX_DROPPED_SHARE = 0.25

NOTES_PROMPT = (Path(__file__).parent / "prompts" / "notes.txt").read_text(encoding="utf-8")

# --- what the model returns (no ids, no lecture_id: the code adds those) ---------------------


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


def notes_request(extraction: ExtractionResult, output_language: str) -> LLMRequest:
    blocks = source_blocks(extraction)
    return LLMRequest(
        task=Task.NOTES,
        content=[*blocks, Text(_notes_task(extraction, output_language))],
        output=DraftNotes,
        effort="medium",
        cache_prefix=len(blocks),
    )


def notes_gate(extraction: ExtractionResult):
    """Escalate when too much of the draft can't be traced back to the lecture."""

    def gate(draft: DraftNotes) -> str | None:
        content, dropped = _to_contract(draft, extraction, uuid4())
        if not content.sections:
            return "no notes could be traced back to the lecture"
        total = dropped + _item_count(content)
        if total and dropped / total > MAX_DROPPED_SHARE:
            return f"{dropped} of {total} note items had no valid citation"
        return None

    return gate


def generate_notes(
    extraction: ExtractionResult,
    lecture_id: UUID,
    output_language: str,
    *,
    premium: bool = False,
) -> NotesResult:
    result = llm.generate(
        notes_request(extraction, output_language),
        extraction=extraction,
        gate=notes_gate(extraction),
        premium=premium,
    )
    return finish_notes(result.output, result.model, extraction, lecture_id, output_language)


def finish_notes(
    draft: DraftNotes,
    served_by: str,
    extraction: ExtractionResult,
    lecture_id: UUID,
    output_language: str,
) -> NotesResult:
    """Draft -> contract Note (+ verification). Also used for batch results."""
    content, dropped = _to_contract(draft, extraction, lecture_id)
    if not content.sections:
        raise GenerationError("No notes could be traced back to the lecture.")
    if dropped:
        log.warning("Dropped %d note items without a valid citation", dropped)

    # A bullet is verified when one of its quotes really is in the place it cites (#112).
    # The optional model pass (VERIFY_NOTES) can still overrule that, at one extra call.
    for section in content.sections:
        for bullet in section.bullets:
            bullet.verified = grounded(bullet.citations, extraction)
    if settings.verify_notes:
        _verify(source_blocks(extraction), content)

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
        return clean_citations(drafts, extraction, lecture_id)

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
        summary_citations = [start_citation(extraction, lecture_id)]

    content = NoteContent(
        summary=NoteSummary(text=draft.summary.strip(), citations=summary_citations),
        sections=sections,
        key_concepts=key_concepts,
        glossary=glossary,
        exam_topics=exam_topics,
    )
    return content, dropped


# --- faithfulness check -------------------------------------------------------------------


def _verify(blocks: list, content: NoteContent) -> None:
    """Mark each bullet `verified` if the source supports it. Failure here is not fatal."""
    bullets = {b.id: b for s in content.sections for b in s.bullets}
    listing = "\n".join(f"{bullet_id}: {b.text}" for bullet_id, b in bullets.items())
    task = (
        "Check these study-note bullets against the lecture source above. For each bullet id, "
        "set supported=true only if the source clearly states or directly implies everything "
        "in the bullet; otherwise false. Return one check per id.\n\n" + listing
    )
    try:
        result = llm.generate(
            LLMRequest(
                task=Task.VERIFY_NOTES,
                content=[*blocks, Text(task)],
                output=VerificationResult,
                effort="low",
                max_tokens=16000,
                cache_prefix=len(blocks),
            )
        ).output
    except GenerationError as exc:
        log.warning("Note verification skipped: %s", exc.message)
        return
    for check in result.checks:
        if check.id in bullets:
            bullets[check.id].verified = check.supported


def _item_count(content: NoteContent) -> int:
    return (
        sum(len(s.bullets) for s in content.sections)
        + len(content.key_concepts)
        + len(content.glossary)
        + len(content.exam_topics)
    )
