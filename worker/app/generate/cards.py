"""Lecture -> flashcards and multiple-choice quiz questions (docs/contracts.md 2.6, 2.9)."""

import logging
import random
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from pathlib import Path
from uuid import UUID, uuid4

from pydantic import BaseModel

from app import llm
from app.config import settings
from app.extract import ExtractionResult
from app.generate.citations import DraftCitation, clean_citations, unsupported
from app.generate.source import describe_source, source_blocks
from app.llm import GenerationError, LLMRequest, Task, Text
from app.models import (
    BloomLevel,
    Difficulty,
    Flashcard,
    Note,
    QuizOption,
    QuizQuestion,
)

log = logging.getLogger(__name__)

# Escalate to the premium tier below these counts (after validation).
MIN_CARDS = 5
MIN_QUESTIONS = 3

CARDS_PROMPT = (Path(__file__).parent / "prompts" / "cards.txt").read_text(encoding="utf-8")
OPTION_IDS = ("a", "b", "c", "d")
HIGHER_ORDER = {BloomLevel.APPLY, BloomLevel.ANALYZE, BloomLevel.EVALUATE, BloomLevel.CREATE}

# --- what Claude returns -------------------------------------------------------------------


class DraftFlashcard(BaseModel):
    front: str
    back: str
    concept_id: str | None
    bloom_level: BloomLevel
    citations: list[DraftCitation]


class DraftQuestion(BaseModel):
    question: str
    correct_answer: str
    wrong_answers: list[str]
    explanation: str
    topic: str
    concept_id: str | None
    bloom_level: BloomLevel
    difficulty: Difficulty
    citations: list[DraftCitation]


class DraftCards(BaseModel):
    flashcards: list[DraftFlashcard]
    questions: list[DraftQuestion]


class QuestionCheck(BaseModel):
    id: str
    ok: bool
    problem: str | None


class QuestionReview(BaseModel):
    checks: list[QuestionCheck]


# --- public API ----------------------------------------------------------------------------


@dataclass
class CardsResult:
    flashcards: list[Flashcard]
    questions: list[QuizQuestion]
    dropped: int  # failed code checks (no valid citation or quote, bad options, duplicates)
    rejected: int  # failed the optional model review pass (REVIEW_QUESTIONS)


# Appended to the task when flashcards and quiz are made by two calls at once (#189).
ONLY_FLASHCARDS = (
    "For this request write ONLY the flashcards (follow every flashcard rule above) "
    "and return an empty questions list. The quiz is written separately."
)
ONLY_QUESTIONS = (
    "For this request write ONLY the quiz questions (follow every quiz rule above) "
    "and return an empty flashcards list. The flashcards are written separately."
)


def cards_request(extraction: ExtractionResult, note: Note, part: str | None = None) -> LLMRequest:
    """`part` None: flashcards and quiz in one call (also used for batches);
    "flashcards" / "questions": only that half (#189)."""
    blocks = source_blocks(extraction)
    task = _cards_task(extraction, note)
    if part == "flashcards":
        task += "\n\n" + ONLY_FLASHCARDS
    elif part == "questions":
        task += "\n\n" + ONLY_QUESTIONS
    return LLMRequest(
        task=Task.CARDS,
        content=[*blocks, Text(task)],
        output=DraftCards,
        effort="medium",
        cache_prefix=len(blocks),
    )


def cards_gate(extraction: ExtractionResult, note: Note, part: str | None = None):
    """Escalate when too few usable flashcards or questions survive validation.
    With `part`, only that half is checked."""

    def gate(draft: DraftCards) -> str | None:
        concept_ids = {k.id for k in note.content.key_concepts}
        cards, _ = _flashcards(draft, extraction, note.lecture_id, uuid4(), concept_ids)
        questions, _ = _questions(draft, extraction, note.lecture_id, uuid4(), concept_ids)
        if not draft.flashcards and not draft.questions:
            return None  # none on purpose: course administration only (#199); don't escalate
        if part == "flashcards":
            return (
                None if len(cards) >= MIN_CARDS else f"only {len(cards)} flashcards passed checks"
            )
        if part == "questions":
            if len(questions) >= MIN_QUESTIONS:
                return None
            return f"only {len(questions)} questions passed checks"
        if len(cards) < MIN_CARDS or len(questions) < MIN_QUESTIONS:
            return f"only {len(cards)} flashcards and {len(questions)} questions passed checks"
        return None

    return gate


def generate_cards(
    extraction: ExtractionResult,
    note: Note,
    course_id: UUID,
    *,
    premium: bool = False,
) -> CardsResult:
    """Uses the lecture's notes for concept ids and exam topics; same cached source blocks.

    With `parallel_cards`, flashcards and quiz are two calls running at the same time, each
    with its own checks and escalation (#189); otherwise one call makes both."""
    if not settings.parallel_cards:
        result = llm.generate(
            cards_request(extraction, note),
            extraction=extraction,
            gate=cards_gate(extraction, note),
            premium=premium,
        )
        return finish_cards(result.output, extraction, note, course_id)

    def run(part: str) -> DraftCards:
        return llm.generate(
            cards_request(extraction, note, part),
            extraction=extraction,
            gate=cards_gate(extraction, note, part),
            premium=premium,
        ).output

    with ThreadPoolExecutor(max_workers=2, thread_name_prefix="cards") as pool:
        flash = pool.submit(run, "flashcards")
        quiz = pool.submit(run, "questions")
        draft = DraftCards(flashcards=flash.result().flashcards, questions=quiz.result().questions)
    return finish_cards(draft, extraction, note, course_id)


def finish_cards(
    draft: DraftCards, extraction: ExtractionResult, note: Note, course_id: UUID
) -> CardsResult:
    """Draft -> contract flashcards/questions (+ review). Also used for batch results."""
    blocks = source_blocks(extraction)
    concept_ids = {k.id for k in note.content.key_concepts}
    flashcards, dropped_cards = _flashcards(
        draft, extraction, note.lecture_id, course_id, concept_ids
    )
    questions, dropped_questions = _questions(
        draft, extraction, note.lecture_id, course_id, concept_ids
    )

    rejected = 0
    if settings.review_questions and questions:
        questions, rejected = _review(blocks, questions)

    if not flashcards and not questions:
        if not draft.flashcards and not draft.questions:
            # The model returned none on purpose: the source is only course administration
            # (rules, grading, deadlines), which gets no flashcards or quiz (#199).
            return CardsResult(flashcards=[], questions=[], dropped=0, rejected=0)
        raise GenerationError("No flashcards or questions passed the checks.")

    higher = sum(q.bloom_level in HIGHER_ORDER for q in questions)
    if questions and higher * 3 < len(questions):
        log.warning("Only %d of %d questions are apply-level or higher", higher, len(questions))

    return CardsResult(
        flashcards=flashcards,
        questions=questions,
        dropped=dropped_cards + dropped_questions,
        rejected=rejected,
    )


# --- prompt --------------------------------------------------------------------------------


def _cards_task(extraction: ExtractionResult, note: Note) -> str:
    concepts = (
        "\n".join(f"{k.id}: {k.term} - {k.explanation}" for k in note.content.key_concepts)
        or "(none)"
    )
    topics = "\n".join(f"- {t.topic}: {t.why}" for t in note.content.exam_topics) or "(none)"
    return CARDS_PROMPT.format(
        source_description=describe_source(extraction),
        output_language=note.language,
        key_concepts=concepts,
        exam_topics=topics,
    ).strip()


# --- code checks ---------------------------------------------------------------------------


def _norm(text: str) -> str:
    return " ".join(text.lower().split())


def _flashcards(
    draft: DraftCards,
    extraction: ExtractionResult,
    lecture_id: UUID,
    course_id: UUID,
    concept_ids: set[str],
) -> tuple[list[Flashcard], int]:
    cards, seen, dropped = [], set(), 0
    for card in draft.flashcards:
        front, back = card.front.strip(), card.back.strip()
        citations = clean_citations(card.citations, extraction, lecture_id)
        if (
            not front
            or not back
            or not citations
            or _norm(front) in seen
            or unsupported(citations, extraction)
        ):
            dropped += 1
            continue
        seen.add(_norm(front))
        cards.append(
            Flashcard(
                id=uuid4(),
                lecture_id=lecture_id,
                course_id=course_id,
                front=front,
                back=back,
                concept_id=card.concept_id if card.concept_id in concept_ids else None,
                bloom_level=card.bloom_level,
                citations=citations,
            )
        )
    return cards, dropped


def _questions(
    draft: DraftCards,
    extraction: ExtractionResult,
    lecture_id: UUID,
    course_id: UUID,
    concept_ids: set[str],
) -> tuple[list[QuizQuestion], int]:
    questions, seen, dropped = [], set(), 0
    for q in draft.questions:
        text = q.question.strip()
        correct = q.correct_answer.strip()
        wrong = [w.strip() for w in q.wrong_answers]
        options = [correct, *wrong]
        citations = clean_citations(q.citations, extraction, lecture_id)
        valid = (
            text
            and _norm(text) not in seen
            and len(wrong) == 3
            and all(options)
            and len({_norm(o) for o in options}) == 4
            and citations
            and not unsupported(citations, extraction)
        )
        if not valid:
            dropped += 1
            continue
        seen.add(_norm(text))

        question_id = uuid4()
        # Shuffle so the correct answer is not always first; seeded by the question id so a
        # stored question always has the same order.
        order = list(range(4))
        random.Random(question_id.int).shuffle(order)
        shuffled = [options[i] for i in order]
        correct_id = OPTION_IDS[order.index(0)]

        questions.append(
            QuizQuestion(
                id=question_id,
                lecture_id=lecture_id,
                course_id=course_id,
                question=text,
                options=[
                    QuizOption(id=i, text=t) for i, t in zip(OPTION_IDS, shuffled, strict=True)
                ],
                correct_option_id=correct_id,
                explanation=q.explanation.strip(),
                topic=q.topic.strip(),
                concept_id=q.concept_id if q.concept_id in concept_ids else None,
                bloom_level=q.bloom_level,
                difficulty=q.difficulty,
                citations=citations,
            )
        )
    return questions, dropped


# --- review pass ---------------------------------------------------------------------------


def _review(blocks: list, questions: list[QuizQuestion]) -> tuple[list[QuizQuestion], int]:
    """Drop questions a reviewer finds wrong or ambiguous. Failure here is not fatal."""
    by_ref = {f"q{i}": q for i, q in enumerate(questions, start=1)}
    listing = "\n\n".join(
        f"{ref}: {q.question}\n"
        + "\n".join(f"  {o.id}) {o.text}" for o in q.options)
        + f"\n  marked correct: {q.correct_option_id}"
        for ref, q in by_ref.items()
    )
    task = (
        "Review these multiple-choice questions against the lecture source above. For each id, "
        "set ok=false and describe the problem if any of these hold: the marked answer is not "
        "correct according to the lecture; more than one option could be defended as correct; "
        "the question is ambiguous or depends on information not in the lecture; or the answer "
        "is given away by the wording. Otherwise ok=true and problem=null. Return one check per "
        "id.\n\n" + listing
    )
    try:
        review = llm.generate(
            LLMRequest(
                task=Task.REVIEW_QUESTIONS,
                content=[*blocks, Text(task)],
                output=QuestionReview,
                effort="low",
                max_tokens=16000,
                cache_prefix=len(blocks),
            )
        ).output
    except GenerationError as exc:
        log.warning("Question review skipped: %s", exc.message)
        return questions, 0

    bad = {c.id for c in review.checks if not c.ok}
    for check in review.checks:
        if not check.ok:
            log.info("Rejected question %s: %s", check.id, check.problem)
    kept = [q for ref, q in by_ref.items() if ref not in bad]
    return kept, len(questions) - len(kept)
