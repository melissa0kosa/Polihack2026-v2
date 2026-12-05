"""Contract models shared with the app and Supabase (docs/contracts.md, section 2).

Field names and shapes must match the contract exactly. Change them only through a
`contract` issue.
"""

from datetime import datetime
from enum import StrEnum
from typing import Literal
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


class BloomLevel(StrEnum):
    REMEMBER = "remember"
    UNDERSTAND = "understand"
    APPLY = "apply"
    ANALYZE = "analyze"
    EVALUATE = "evaluate"
    CREATE = "create"


class Difficulty(StrEnum):
    EASY = "easy"
    MEDIUM = "medium"
    HARD = "hard"


class Flashcard(BaseModel):
    """docs/contracts.md 2.6"""

    id: UUID
    lecture_id: UUID
    course_id: UUID
    front: str
    back: str
    concept_id: str | None = None
    bloom_level: BloomLevel
    citations: list[Citation]


class QuizOption(BaseModel):
    id: Literal["a", "b", "c", "d"]
    text: str


class QuizQuestion(BaseModel):
    """docs/contracts.md 2.9"""

    id: UUID
    lecture_id: UUID
    course_id: UUID
    question: str
    options: list[QuizOption] = Field(min_length=4, max_length=4)
    correct_option_id: Literal["a", "b", "c", "d"]
    explanation: str
    topic: str
    concept_id: str | None = None
    bloom_level: BloomLevel
    difficulty: Difficulty
    citations: list[Citation]

    @model_validator(mode="after")
    def _options_are_a_to_d(self) -> "QuizQuestion":
        if [o.id for o in self.options] != ["a", "b", "c", "d"]:
            raise ValueError("options must have ids a, b, c, d in order")
        return self


class ConceptLinkType(StrEnum):
    """docs/contracts.md (knowledge graph, #173)."""

    PREREQUISITE = "prerequisite"  # `from` must be understood before `to`
    RELATED = "related"
    PART_OF = "part_of"  # `from` is a part of `to`
    SAME_AS = "same_as"  # the same concept in two lectures


class ConceptLink(BaseModel):
    """A link between two key concepts (`Note.content.key_concepts[].id`) of one course.

    Owned by `from_lecture_id`: reprocessing that lecture replaces its links.
    """

    id: UUID
    course_id: UUID
    from_lecture_id: UUID
    from_concept_id: str
    to_lecture_id: UUID
    to_concept_id: str
    type: ConceptLinkType
    evidence: Citation | None = None
