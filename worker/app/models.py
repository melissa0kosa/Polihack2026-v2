"""Contract models shared with the app and Supabase (docs/contracts.md, section 2).

Field names and shapes must match the contract exactly. Change them only through a
`contract` issue.
"""

from datetime import datetime
from uuid import UUID

from pydantic import BaseModel, Field, model_validator


class Citation(BaseModel):
    """docs/contracts.md 2.4. At least one of `slide` or `start_sec` is set."""

    lecture_id: UUID
    slide: int | None = Field(default=None, ge=1)
    start_sec: float | None = Field(default=None, ge=0)
    end_sec: float | None = Field(default=None, ge=0)
    quote: str | None = Field(default=None, max_length=200)

    @model_validator(mode="after")
    def _has_location(self) -> "Citation":
        if self.slide is None and self.start_sec is None:
            raise ValueError("citation needs a slide or a start_sec")
        return self


class NoteSummary(BaseModel):
    text: str
    citations: list[Citation]


class NoteBullet(BaseModel):
    id: str
    text: str
    citations: list[Citation]
    verified: bool = False


class NoteSection(BaseModel):
    id: str
    heading: str
    bullets: list[NoteBullet]


class KeyConcept(BaseModel):
    id: str
    term: str
    explanation: str
    example: str | None = None
    citations: list[Citation]


class GlossaryEntry(BaseModel):
    term: str
    definition: str
    original_term: str | None = None
    citations: list[Citation]


class ExamTopic(BaseModel):
    id: str
    topic: str
    why: str
    citations: list[Citation]


class NoteContent(BaseModel):
    summary: NoteSummary
    sections: list[NoteSection]
    key_concepts: list[KeyConcept]
    glossary: list[GlossaryEntry]
    exam_topics: list[ExamTopic]


class Note(BaseModel):
    """docs/contracts.md 2.5"""

    id: UUID
    lecture_id: UUID
    language: str
    content: NoteContent
    verified: bool
    model: str
    generated_at: datetime
