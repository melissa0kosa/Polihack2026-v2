"""Study-plan advice: POST /v1/plan/advice (docs/contracts.md 3.3, issue #174).

The app sends a short summary of one plan (no file content); the fast tier suggests review
weights per lecture and per overlapping course, and one or two sentences of advice. The
worker keeps nothing. Everything the model returns is checked here: unknown ids are dropped,
factors clamped to 0.5-2.0, one weight per id, and the text cut to 300 characters. The app's
planner clamps again and stays in charge.
"""

import json
import logging
from datetime import date
from typing import Literal
from uuid import UUID

from pydantic import BaseModel, Field

from app import llm
from app.llm import LLMRequest, Task, Text

log = logging.getLogger(__name__)

MIN_FACTOR = 0.5
MAX_FACTOR = 2.0
MAX_ADVICE_CHARS = 300

Weekday = Literal["mon", "tue", "wed", "thu", "fri", "sat", "sun"]


# --- contract shapes (§3.3) ------------------------------------------------------------


class AdvicePreferences(BaseModel):
    session_minutes: int | None = Field(default=None, ge=15, le=120)
    task_order: str | None = Field(default=None, max_length=40)
    mix: str | None = Field(default=None, max_length=40)


class AdviceLecture(BaseModel):
    lecture_id: UUID
    title: str = Field(max_length=300)
    learned: bool
    quiz_score: float | None = Field(default=None, ge=0, le=1)
    avg_lapses: float | None = Field(default=None, ge=0)
    planned_minutes: int = Field(ge=0)


class OtherExam(BaseModel):
    course_id: UUID
    course_title: str = Field(max_length=300)
    exam_date: date
    remaining_minutes: int = Field(ge=0)
    avg_quiz_score: float | None = Field(default=None, ge=0, le=1)


class AdviceRequest(BaseModel):
    course_id: UUID
    goal: Literal["exam", "catch_up", "keep_up", "revise"]
    days_left: int | None = Field(default=None, ge=0)
    output_language: str = Field(default="en", min_length=2, max_length=35)
    pace: float | None = Field(default=None, gt=0)
    weekday_done_rate: dict[Weekday, float | None] = Field(default_factory=dict)
    preferences: AdvicePreferences = Field(default_factory=AdvicePreferences)
    lectures: list[AdviceLecture] = Field(min_length=1, max_length=100)
    other_exams: list[OtherExam] = Field(default_factory=list, max_length=10)


class LectureWeight(BaseModel):
    lecture_id: UUID
    factor: float


class CourseWeight(BaseModel):
    course_id: UUID
    factor: float


class AdviceResponse(BaseModel):
    weights: list[LectureWeight]
    course_weights: list[CourseWeight]
    advice_text: str


# --- model output ------------------------------------------------------------------------


class DraftWeight(BaseModel):
    id: str = Field(description="A lecture_id from the summary.")
    factor: float = Field(description="0.5-2.0: more (above 1) or less (below 1) review time.")


class DraftCourseWeight(BaseModel):
    id: str = Field(description="This plan's course_id or a course_id from other_exams.")
    factor: float = Field(description="0.5-2.0: how much more urgent this course is.")


class DraftAdvice(BaseModel):
    weights: list[DraftWeight] = Field(
        description="Only lectures that need noticeably more or less review; usually 0-5."
    )
    course_weights: list[DraftCourseWeight] = Field(
        description="Only when other exams overlap; otherwise empty."
    )
    advice_text: str = Field(description="1-2 short sentences for the student.")


def _prompt(body: AdviceRequest) -> str:
    summary = body.model_dump(mode="json", exclude={"output_language"})
    return (
        "You advise a student on their study plan. A planner already made the plan; you only "
        "suggest small corrections. From the summary below:\n"
        "- weights: lectures that need noticeably MORE review (factor 1.2-2.0: weak quiz "
        "scores, many lapses) or LESS (0.5-0.8: strong and learned). Leave out the rest.\n"
        "- course_weights: only if other_exams is not empty: how to share the days between "
        "this course and the other exams (closer and weaker = higher).\n"
        f"- advice_text: 1-2 short, concrete, encouraging sentences in the language "
        f"'{body.output_language}', at most {MAX_ADVICE_CHARS} characters, that explain the "
        "most important change (e.g. a weak lecture, a weekday they rarely study, a close "
        "exam). No greetings, no lists, no markdown.\n\n"
        f"Summary (JSON):\n{json.dumps(summary, ensure_ascii=False)}"
    )


def _clamp(factor: float) -> float:
    if factor != factor:  # NaN
        return 1.0
    return round(min(MAX_FACTOR, max(MIN_FACTOR, factor)), 2)


def _uuid(value: str) -> UUID | None:
    try:
        return UUID(value.strip())
    except (ValueError, AttributeError):
        return None


def _text(text: str) -> str:
    text = " ".join(text.split())
    if len(text) <= MAX_ADVICE_CHARS:
        return text
    cut = text[: MAX_ADVICE_CHARS - 1]
    end = max(cut.rfind(". "), cut.rfind("! "), cut.rfind("? "))
    return cut[: end + 1] if end > 40 else cut.rstrip() + "…"


def advise(body: AdviceRequest) -> AdviceResponse:
    """Asks the fast tier for advice and checks its answer. Raises GenerationError /
    QuotaExceeded like every generation."""
    request = LLMRequest(
        task=Task.PLAN_ADVICE,
        content=[Text(_prompt(body))],
        output=DraftAdvice,
        effort="low",
        max_tokens=1200,
    )
    draft: DraftAdvice = llm.generate(request).output

    lecture_ids = {lec.lecture_id for lec in body.lectures}
    weights: dict[UUID, float] = {}
    for w in draft.weights:
        lid = _uuid(w.id)
        if lid in lecture_ids and lid not in weights:
            weights[lid] = _clamp(w.factor)

    course_ids = {body.course_id, *(e.course_id for e in body.other_exams)}
    course_weights: dict[UUID, float] = {}
    if body.other_exams:
        for w in draft.course_weights:
            cid = _uuid(w.id)
            if cid in course_ids and cid not in course_weights:
                course_weights[cid] = _clamp(w.factor)

    dropped = len(draft.weights) - len(weights)
    if dropped:
        log.info("Plan advice: dropped %d weights with unknown or repeated ids", dropped)
    return AdviceResponse(
        weights=[LectureWeight(lecture_id=k, factor=v) for k, v in weights.items()],
        course_weights=[CourseWeight(course_id=k, factor=v) for k, v in course_weights.items()],
        advice_text=_text(draft.advice_text),
    )
