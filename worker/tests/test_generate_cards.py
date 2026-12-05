from collections import Counter
from datetime import UTC, datetime
from uuid import uuid4

import pytest

from app.config import settings
from app.extract import ExtractedSlide, ExtractionResult, SourceKind
from app.generate.cards import (
    DraftCards,
    DraftFlashcard,
    DraftQuestion,
    QuestionCheck,
    QuestionReview,
)
from app.generate.citations import DraftCitation
from app.llm import GenerationError
from app.models import (
    Citation,
    ExamTopic,
    Flashcard,
    KeyConcept,
    Note,
    NoteBullet,
    NoteContent,
    NoteSection,
    NoteSummary,
    QuizQuestion,
)
from tests.fakes import FakeClaude, reply, run_cards

LECTURE, COURSE = uuid4(), uuid4()


def slides(n=5) -> ExtractionResult:
    return ExtractionResult(
        kind=SourceKind.SLIDES,
        slides=[ExtractedSlide(slide=i, text=f"Slide {i} " * 20) for i in range(1, n + 1)],
    )


def note(language="en") -> Note:
    c = [Citation(lecture_id=LECTURE, slide=1)]
    return Note(
        id=uuid4(),
        lecture_id=LECTURE,
        language=language,
        content=NoteContent(
            summary=NoteSummary(text="Heaps.", citations=c),
            sections=[
                NoteSection(
                    id="s1", heading="h", bullets=[NoteBullet(id="s1b1", text="b", citations=c)]
                )
            ],
            key_concepts=[
                KeyConcept(
                    id="k1", term="Heap property", explanation="Parent <= children.", citations=c
                )
            ],
            glossary=[],
            exam_topics=[
                ExamTopic(id="e1", topic="Insert cost", why="Lecturer said so.", citations=c)
            ],
        ),
        verified=True,
        model="claude-opus-5-5",
        generated_at=datetime.now(UTC),
    )


def cite(slide=2, quote=None):
    # The fixture slides read "Slide N Slide N ...", so this quote is really in slide N.
    quote = f"Slide {slide}" if quote is None else quote
    return DraftCitation(slide=slide, start_sec=None, end_sec=None, quote=quote)


def card(front="What is a heap?", back="A complete tree with the heap property.", **kw):
    data = dict(front=front, back=back, concept_id="k1", bloom_level="remember", citations=[cite()])
    data.update(kw)
    return DraftFlashcard(**data)


def question(text="Where is the minimum of a min-heap?", **kw):
    data = dict(
        question=text,
        correct_answer="At the root",
        wrong_answers=["In the last leaf", "In the leftmost leaf", "Anywhere"],
        explanation="Heap property.",
        topic="Heap property",
        concept_id="k1",
        bloom_level="apply",
        difficulty="easy",
        citations=[cite(3)],
    )
    data.update(kw)
    return DraftQuestion(**data)


def review_all_ok(n):
    return QuestionReview(
        checks=[QuestionCheck(id=f"q{i}", ok=True, problem=None) for i in range(1, n + 1)]
    )


# --- happy path ----------------------------------------------------------------------------


def test_cards_and_questions_end_to_end():
    draft = DraftCards(flashcards=[card()], questions=[question()])
    claude = FakeClaude(reply(draft), reply(review_all_ok(1)))

    result = run_cards(slides(), note(), COURSE, client=claude)

    (flashcard,) = result.flashcards
    Flashcard.model_validate(flashcard.model_dump())
    assert (flashcard.lecture_id, flashcard.course_id) == (LECTURE, COURSE)
    assert flashcard.concept_id == "k1" and flashcard.citations[0].slide == 2

    (q,) = result.questions
    QuizQuestion.model_validate(q.model_dump())
    assert [o.id for o in q.options] == ["a", "b", "c", "d"]
    correct = next(o.text for o in q.options if o.id == q.correct_option_id)
    assert correct == "At the root"
    assert sorted(o.text for o in q.options) == sorted(
        ["At the root", "In the last leaf", "In the leftmost leaf", "Anywhere"]
    )
    assert (result.dropped, result.rejected) == (0, 0)


def test_prompt_contains_concepts_topics_language_and_uses_cached_source(model_passes):
    claude = FakeClaude(
        reply(DraftCards(flashcards=[card()], questions=[question()])), reply(review_all_ok(1))
    )

    run_cards(slides(), note(language="ro"), COURSE, client=claude)

    first = claude.calls[0]
    assert first["model"] == "claude-opus-5-5" and first["output_format"] is DraftCards
    task = first["messages"][0]["content"][-1]["text"]
    assert "k1: Heap property - Parent <= children." in task
    assert "- Insert cost: Lecturer said so." in task
    assert 'BCP-47 code "ro"' in task
    review = claude.calls[1]
    assert review["output_format"] is QuestionReview and review["output_config"] == {
        "effort": "low"
    }
    assert review["messages"][0]["content"][:-1] == first["messages"][0]["content"][:-1]
    assert "marked correct:" in review["messages"][0]["content"][-1]["text"]


def test_correct_answer_position_is_spread_out():
    questions = [question(text=f"Question {i}?") for i in range(40)]
    claude = FakeClaude(
        reply(DraftCards(flashcards=[], questions=questions)), reply(review_all_ok(40))
    )

    result = run_cards(slides(), note(), COURSE, client=claude)

    positions = Counter(q.correct_option_id for q in result.questions)
    assert len(positions) == 4, positions  # not always "a"


# --- code checks ---------------------------------------------------------------------------


def test_bad_flashcards_are_dropped():
    draft = DraftCards(
        flashcards=[
            card(),
            card(front="  what IS a   heap? "),  # duplicate front
            card(front="Q", back=" "),  # empty back
            card(front="Uncited?", citations=[cite(99)]),  # slide does not exist
            card(front="Other?", concept_id="k42"),  # unknown concept -> kept, concept cleared
        ],
        questions=[],
    )
    result = run_cards(slides(), note(), COURSE, client=FakeClaude(reply(draft)))

    assert [c.front for c in result.flashcards] == ["What is a heap?", "Other?"]
    assert result.flashcards[1].concept_id is None
    assert result.dropped == 3


@pytest.mark.parametrize(
    "bad",
    [
        {"wrong_answers": ["x", "y"]},  # too few distractors
        {"wrong_answers": ["x", "y", "z", "w"]},  # too many
        {"wrong_answers": ["x", "at  the ROOT", "z"]},  # distractor equals the answer
        {"wrong_answers": ["x", "x", "z"]},  # duplicate distractors
        {"wrong_answers": ["x", "", "z"]},  # empty option
        {"correct_answer": " "},
        {"citations": []},
        {"question": "  "},
    ],
)
def test_bad_questions_are_dropped(bad):
    draft = DraftCards(flashcards=[card()], questions=[question(**bad)])
    result = run_cards(slides(), note(), COURSE, client=FakeClaude(reply(draft)))
    assert result.questions == [] and result.dropped == 1


def test_duplicate_questions_are_dropped():
    draft = DraftCards(flashcards=[], questions=[question(), question()])
    claude = FakeClaude(reply(draft), reply(review_all_ok(1)))
    result = run_cards(slides(), note(), COURSE, client=claude)
    assert len(result.questions) == 1 and result.dropped == 1


def test_nothing_usable_is_an_error():
    draft = DraftCards(flashcards=[card(citations=[])], questions=[question(citations=[])])
    with pytest.raises(GenerationError):
        run_cards(slides(), note(), COURSE, client=FakeClaude(reply(draft)))


# --- review pass ---------------------------------------------------------------------------


def test_review_rejects_flagged_questions(model_passes):
    draft = DraftCards(flashcards=[], questions=[question(text="Q1?"), question(text="Q2?")])
    review = QuestionReview(
        checks=[
            QuestionCheck(id="q1", ok=False, problem="two options are correct"),
            QuestionCheck(id="q2", ok=True, problem=None),
        ]
    )
    result = run_cards(slides(), note(), COURSE, client=FakeClaude(reply(draft), reply(review)))
    assert [q.question for q in result.questions] == ["Q2?"] and result.rejected == 1


def test_review_failure_keeps_questions(model_passes):
    draft = DraftCards(flashcards=[], questions=[question()])
    claude = FakeClaude(reply(draft), reply(None, stop_reason="refusal"))
    result = run_cards(slides(), note(), COURSE, client=claude)
    assert len(result.questions) == 1 and result.rejected == 0


def test_review_can_be_disabled(monkeypatch):
    monkeypatch.setattr(settings, "review_questions", False)
    claude = FakeClaude(reply(DraftCards(flashcards=[], questions=[question()])))
    run_cards(slides(), note(), COURSE, client=claude)
    assert len(claude.calls) == 1


def test_generation_refusal_raises():
    with pytest.raises(GenerationError):
        run_cards(slides(), note(), COURSE, client=FakeClaude(reply(None, stop_reason="refusal")))


# --- code checks instead of the review pass (#112) -------------------------------------------


def test_by_default_one_model_call_and_quotes_are_checked():
    draft = DraftCards(
        flashcards=[
            card(front="Kept?"),
            card(front="Quote elsewhere?", citations=[cite(2, quote="Slide 4")]),
            card(
                front="No quote?",
                citations=[DraftCitation(slide=2, start_sec=None, end_sec=None, quote=None)],
            ),
        ],
        questions=[
            question(text="Kept question?"),
            question(text="Invented quote?", citations=[cite(3, quote="heaps are sorted arrays")]),
        ],
    )
    claude = FakeClaude(reply(draft))
    result = run_cards(slides(), note(), COURSE, client=claude)
    assert len(claude.calls) == 1  # no review call
    assert [c.front for c in result.flashcards] == ["Kept?"]
    assert [q.question for q in result.questions] == ["Kept question?"]
    assert result.dropped == 3 and result.rejected == 0


def test_slides_without_text_cannot_be_checked_so_items_are_kept():
    scanned = ExtractionResult(
        kind=SourceKind.SLIDES, slides=[ExtractedSlide(slide=i, text="") for i in range(1, 6)]
    )
    draft = DraftCards(flashcards=[card()], questions=[question()])
    result = run_cards(scanned, note(), COURSE, client=FakeClaude(reply(draft)))
    assert len(result.flashcards) == 1 and len(result.questions) == 1


def test_a_citation_with_a_real_quote_saves_an_item_with_a_bad_one():
    q = question(citations=[cite(3, quote="not there"), cite(3)])
    result = run_cards(
        slides(), note(), COURSE, client=FakeClaude(reply(DraftCards(flashcards=[], questions=[q])))
    )
    assert len(result.questions) == 1


# --- flashcards and quiz in parallel (#189) --------------------------------------------------


class PartFake(FakeClaude):
    """Answers each cards call by the part its task asks for (calls run in any order)."""

    def __init__(self, flash, quiz):
        super().__init__()
        self.flash, self.quiz = flash, quiz

    def _parse(self, **kwargs):
        self.calls.append(kwargs)
        task = kwargs["messages"][0]["content"][-1]["text"]
        return reply(self.flash if "ONLY the flashcards" in task else self.quiz)


def test_parallel_parts_are_merged(monkeypatch):
    monkeypatch.setattr(settings, "parallel_cards", True)
    many_cards = [card(front=f"Card {i}?") for i in range(6)]
    many_qs = [question(text=f"Question {i}?") for i in range(4)]
    # Each call may (wrongly) return the other half too: only its own half is kept.
    fake = PartFake(
        DraftCards(flashcards=many_cards, questions=[question(text="Stray?")]),
        DraftCards(flashcards=[card(front="Stray card?")], questions=many_qs),
    )

    result = run_cards(slides(), note(), COURSE, client=fake)

    assert len(fake.calls) == 2
    tasks = [c["messages"][0]["content"][-1]["text"] for c in fake.calls]
    assert sum("ONLY the flashcards" in t for t in tasks) == 1
    assert sum("ONLY the quiz questions" in t for t in tasks) == 1
    # Both reuse the same cached source blocks and keep concepts/topics.
    assert tasks[0] != tasks[1] and all("k1: Heap property" in t for t in tasks)
    fronts = {f.front for f in result.flashcards}
    assert fronts == {f"Card {i}?" for i in range(6)}
    assert {q.question for q in result.questions} == {f"Question {i}?" for i in range(4)}


def test_parallel_part_failure_fails_cards(monkeypatch):
    monkeypatch.setattr(settings, "parallel_cards", True)

    class Failing(PartFake):
        def _parse(self, **kwargs):
            task = kwargs["messages"][0]["content"][-1]["text"]
            if "ONLY the quiz" in task:
                raise GenerationError("quiz model down")
            return super()._parse(**kwargs)

    fake = Failing(
        DraftCards(flashcards=[card(front=f"C{i}?") for i in range(6)], questions=[]), None
    )
    with pytest.raises(GenerationError):
        run_cards(slides(), note(), COURSE, client=fake)


def test_part_gates_check_only_their_half():
    from app.generate.cards import cards_gate

    only_cards = DraftCards(flashcards=[card(front=f"C{i}?") for i in range(6)], questions=[])
    assert cards_gate(slides(), note(), "flashcards")(only_cards) is None
    assert cards_gate(slides(), note(), "questions")(only_cards) is not None
    assert cards_gate(slides(), note())(only_cards) is not None


# --- course administration gets no flashcards or quiz (#199) ---------------------------------


def test_prompts_tell_the_model_to_skip_course_administration():
    from app.generate.cards import CARDS_PROMPT
    from app.generate.notes import NOTES_PROMPT

    for prompt in (CARDS_PROMPT, NOTES_PROMPT):
        assert "grading and evaluation rules" in prompt and "attendance" in prompt
    assert "return empty flashcards and questions lists" in CARDS_PROMPT


def test_empty_on_purpose_is_not_an_error_or_escalation():
    from app.generate.cards import cards_gate

    empty = DraftCards(flashcards=[], questions=[])
    assert cards_gate(slides(), note())(empty) is None
    assert cards_gate(slides(), note(), "questions")(empty) is None
    claude = FakeClaude(reply(empty))
    result = run_cards(slides(), note(), COURSE, client=claude)
    assert (result.flashcards, result.questions) == ([], []) and len(claude.calls) == 1


def test_items_all_dropped_by_checks_still_fail():
    bad = DraftCards(flashcards=[card(citations=[])], questions=[])
    with pytest.raises(GenerationError):
        run_cards(slides(), note(), COURSE, client=FakeClaude(reply(bad), reply(bad)))
