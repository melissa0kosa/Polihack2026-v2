"""The knowledge graph in chat: `builds_on` and background sources (contracts v11, #313)."""

import re
from datetime import UTC, datetime
from uuid import uuid4

import pytest

from app.chat.answer import DraftAnswer, DraftCitation, answer_question
from app.chat.foundations import CourseGraph
from app.chat.index import build_index
from app.graph import LectureGraph
from app.llm import Task
from app.models import (
    Citation,
    ConceptLink,
    ConceptLinkType,
    KeyConcept,
    Note,
    NoteContent,
    NoteSummary,
)
from app.store import JobStatus, get_store
from tests.test_api import bearer, client  # noqa: F401  (client is a fixture)
from tests.test_chat_answer import add_lecture, ask, fake_llm  # noqa: F401  (fixture)
from tests.test_chat_index import recording, slides

COURSE = uuid4()
HEAPS = uuid4()  # earlier lecture: the heap property, slide 2
SORTING = uuid4()  # later lecture: heap sort, slide 1


def note(lecture_id, *concepts):
    """concepts: (id, term, citation kwargs)"""
    return Note(
        id=uuid4(),
        lecture_id=lecture_id,
        language="en",
        content=NoteContent(
            summary=NoteSummary(text="s", citations=[Citation(lecture_id=lecture_id, slide=1)]),
            sections=[],
            key_concepts=[
                KeyConcept(
                    id=cid,
                    term=term,
                    explanation="e",
                    citations=[Citation(lecture_id=lecture_id, **where)],
                )
                for cid, term, where in concepts
            ],
            glossary=[],
            exam_topics=[],
        ),
        verified=True,
        model="test",
        generated_at=datetime.now(UTC),
    )


def link(from_lecture, from_concept, to_lecture, to_concept, kind):
    return ConceptLink(
        id=uuid4(),
        course_id=COURSE,
        from_lecture_id=from_lecture,
        from_concept_id=from_concept,
        to_lecture_id=to_lecture,
        to_concept_id=to_concept,
        type=kind,
    )


HEAPS_NOTE = note(
    HEAPS,
    ("k1", "Binary heap", {"slide": 1}),
    ("k2", "Heap property", {"slide": 2}),
)
SORTING_NOTE = note(
    SORTING,
    ("k1", "Heap sort", {"slide": 1}),
    ("k2", "Stable sorting", {"slide": 2}),
)
LINKS = [
    # Heap property must be understood before heap sort.
    link(HEAPS, "k2", SORTING, "k1", ConceptLinkType.PREREQUISITE),
    # Heap sort is part of a bigger idea: stable sorting (only for the test).
    link(SORTING, "k1", SORTING, "k2", ConceptLinkType.PART_OF),
    # A related link is not a foundation.
    link(HEAPS, "k1", SORTING, "k1", ConceptLinkType.RELATED),
]


def heaps_index():
    return build_index(
        slides(
            ("A binary heap is a complete binary tree stored in an array.", ""),
            ("Heap property: every parent is smaller than or equal to its children.", ""),
        ),
        HEAPS,
        "Heaps",
        None,
    )


def sorting_index():
    return build_index(
        slides(
            ("Heap sort builds a max-heap and repeatedly removes the largest element.", ""),
            ("A stable sort keeps equal keys in their original order.", ""),
        ),
        SORTING,
        "Sorting",
        None,
    )


def graph():
    return CourseGraph.build([HEAPS_NOTE, SORTING_NOTE], LINKS)


def chunk_on(index, slide):
    return next(c for c in index.chunks if c.slide == slide)


# --- the graph -----------------------------------------------------------------------------


def test_concepts_taught_in_a_source_follow_their_citations():
    g = graph()
    assert g.taught_in([chunk_on(sorting_index(), 1)]) == [(SORTING, "k1")]
    assert g.taught_in([chunk_on(heaps_index(), 2)]) == [(HEAPS, "k2")]


def test_foundations_follow_prerequisite_part_of_and_same_as_but_not_related():
    g = graph()
    found = g.foundations([(SORTING, "k1")])
    assert [(f.item.lecture_id, f.item.concept_id, f.item.link) for f in found] == [
        (HEAPS, "k2", ConceptLinkType.PREREQUISITE),  # strongest first
        (SORTING, "k2", ConceptLinkType.PART_OF),
    ]
    assert found[0].item.term == "Heap property"

    same = CourseGraph.build(
        [HEAPS_NOTE, SORTING_NOTE], [link(SORTING, "k1", HEAPS, "k1", ConceptLinkType.SAME_AS)]
    )
    assert [f.item.term for f in same.foundations([(SORTING, "k1")])] == ["Binary heap"]
    # The direction matters: the earlier concept does not build on the later one.
    assert same.foundations([(HEAPS, "k1")]) == []


def test_a_cited_foundation_is_still_listed_and_dangling_links_are_skipped():
    g = graph()
    # The answer cites heap sort and the heap property: the property is still its foundation.
    found = g.foundations([(SORTING, "k1"), (HEAPS, "k2")])
    assert [(f.item.lecture_id, f.item.concept_id) for f in found] == [
        (HEAPS, "k2"),
        (SORTING, "k2"),
    ]
    dangling = CourseGraph.build(
        [SORTING_NOTE], [link(HEAPS, "k2", SORTING, "k1", ConceptLinkType.PREREQUISITE)]
    )
    assert dangling.empty  # the heaps note is gone: its links are skipped


def test_time_ranges_must_overlap_not_just_touch():
    lecture = uuid4()
    index = build_index(
        recording((0, 30, "first part " * 5), (30, 60, "second part " * 5)), lecture, "R", None
    )
    g = CourseGraph.build([note(lecture, ("k1", "Late", {"start_sec": 30.0, "end_sec": 45.0}))], [])
    first, second = index.chunks[0], index.chunks[-1]
    assert g.taught_in([first]) == []
    assert g.taught_in([second]) == [(lecture, "k1")]


# --- in the answer -------------------------------------------------------------------------


def test_answer_gets_the_foundation_as_background_and_lists_it(fake_llm):  # noqa: F811
    def answer(request):
        prompt = "\n".join(part.text for part in request.content)
        assert "Heap property: every parent" in prompt  # foundation passage added
        assert "are background" in prompt
        return DraftAnswer(
            grounded=True,
            answer="Heap sort removes the largest element [1], relying on the heap property [3].",
            citations=[
                DraftCitation(source=1, quote="repeatedly removes the largest element"),
                DraftCitation(source=3, quote="every parent is smaller"),
            ],
        )

    fake = fake_llm(chat_answer=answer)
    out = answer_question(
        ask("How does heap sort work?"),
        [sorting_index()],
        None,
        graph(),
        [heaps_index()],
    )

    assert fake.tasks() == [Task.CHAT_ANSWER]  # no extra model call
    assert [c.lecture_id for c in out.citations] == [SORTING, HEAPS]
    assert [(b.lecture_id, b.concept_id, b.term) for b in out.builds_on] == [
        (HEAPS, "k2", "Heap property"),
        (SORTING, "k2", "Stable sorting"),
    ]


def test_without_a_graph_or_when_not_grounded_there_are_no_foundations(fake_llm):  # noqa: F811
    def answer(request):
        assert "are background" not in request.content[-1].text
        return DraftAnswer(grounded=False, answer="Not covered.", citations=[])

    fake_llm(chat_answer=answer)
    assert answer_question(ask("q"), [sorting_index()], None).builds_on == []
    assert answer_question(ask("q"), [sorting_index()], None, graph()).builds_on == []


# --- endpoint ------------------------------------------------------------------------------


def test_endpoint_returns_builds_on_from_the_stored_graph(client, fake_llm):  # noqa: F811
    from tests.test_api import USER

    store = get_store()
    heaps = add_lecture(USER, COURSE, status=JobStatus.PROCESSING, order=0)
    sorting = add_lecture(USER, COURSE, status=JobStatus.PROCESSING, order=1)
    heaps_note = note(
        heaps.id, ("k1", "Binary heap", {"slide": 1}), ("k2", "Heap property", {"slide": 2})
    )
    sorting_note = note(sorting.id, ("k1", "Heap sort", {"slide": 1}))
    prerequisite = link(heaps.id, "k2", sorting.id, "k1", ConceptLinkType.PREREQUISITE)
    heaps_idx = build_index(heaps_index_extraction(), heaps.id, "Heaps", None)
    sorting_idx = build_index(sorting_index_extraction(), sorting.id, "Sorting", None)
    for record, n, idx, g in [
        (heaps, heaps_note, heaps_idx, None),
        (sorting, sorting_note, sorting_idx, LectureGraph(links=[prerequisite], concepts=[])),
    ]:
        record.status = JobStatus.READY
        assert store.save_results(record, n, [], [], index=idx, graph=g)

    def answer(request):
        return DraftAnswer(
            grounded=True,
            answer="It removes the largest element [1].",
            citations=[DraftCitation(source=1, quote="removes the largest element")],
        )

    fake_llm(chat_answer=answer)
    body = {
        "messages": [{"role": "user", "content": "heap sort?"}],
        "lecture_ids": [str(sorting.id)],
    }
    r = client.post(f"/v1/courses/{COURSE}/chat", json=body, headers=bearer())
    assert r.status_code == 200, r.text
    assert r.json()["builds_on"] == [
        {
            "lecture_id": str(heaps.id),
            "concept_id": "k2",
            "term": "Heap property",
            "link": "prerequisite",
        }
    ]


def test_endpoint_still_answers_when_the_graph_cannot_be_loaded(
    client,  # noqa: F811
    fake_llm,  # noqa: F811
    monkeypatch,
):
    from app.api import chat as chat_api
    from tests.test_api import USER

    course = uuid4()
    add_lecture(USER, course)
    monkeypatch.setattr(chat_api.CourseGraph, "build", _boom)
    fake_llm(
        chat_answer=DraftAnswer(
            grounded=True,
            answer="Deadlocks [1].",
            citations=[DraftCitation(source=1, quote="deadlocks between processes")],
        )
    )
    body = {"messages": [{"role": "user", "content": "q"}]}
    r = client.post(f"/v1/courses/{course}/chat", json=body, headers=bearer())
    assert r.status_code == 200 and r.json()["builds_on"] == []


def _boom(*_args, **_kwargs):
    raise RuntimeError("broken graph file")


def heaps_index_extraction():
    return slides(
        ("A binary heap is a complete binary tree stored in an array.", ""),
        ("Heap property: every parent is smaller than or equal to its children.", ""),
    )


def sorting_index_extraction():
    return slides(
        ("Heap sort builds a max-heap and repeatedly removes the largest element.", ""),
        ("A stable sort keeps equal keys in their original order.", ""),
    )


# --- notes highlights without embeddings (#335) -------------------------------------------


def test_with_highlights_adds_noted_slides_exam_topics_first_round_robin():
    from app.chat.answer import _with_highlights
    from app.models import ExamTopic

    heaps_note = HEAPS_NOTE.model_copy(deep=True)
    heaps_note.content.exam_topics = [
        ExamTopic(
            id="e1",
            topic="Heap property",
            why="w",
            citations=[Citation(lecture_id=HEAPS, slide=2)],
        )
    ]
    heaps, sorting = heaps_index(), sorting_index()
    found = [chunk_on(sorting, 2)]  # what keyword search found

    out = _with_highlights(found, [heaps, sorting], [heaps_note, SORTING_NOTE])

    assert out[0] is found[0]
    assert [(c.lecture_id, c.slide) for c in out[1:]] == [
        (HEAPS, 2),  # exam topic first
        (SORTING, 1),  # then one from the other lecture
        (HEAPS, 1),
    ]
    assert out[1].label.endswith("(likely exam topic: Heap property)")
    assert out[2].label.endswith("(key concept: Heap sort)")
    assert out[1].text == chunk_on(heaps, 2).text  # real lecture text, citable as usual


def test_broad_question_without_embeddings_reads_the_noted_slides(fake_llm, monkeypatch):  # noqa: F811
    from app.chat import answer as answer_module

    monkeypatch.setattr(answer_module, "SMALL_SCOPE_CHARS", 0)  # force search

    def answer(request):
        prompt = request.content[0].text
        assert "(key concept: Heap property)" in prompt
        n = int(re.search(r'<source n="(\d+)">\n[^\n]*key concept: Heap property', prompt)[1])
        return DraftAnswer(
            grounded=True,
            answer=f"The heap property matters [{n}].",
            citations=[DraftCitation(source=n, quote="every parent is smaller")],
        )

    fake_llm(chat_answer=answer)
    out = answer_question(
        ask("What is likely to be on the exam?"),
        [heaps_index(), sorting_index()],
        None,
        notes=[HEAPS_NOTE, SORTING_NOTE],
    )
    assert out.grounded and out.citations[0].slide == 2
    assert out.citations[0].lecture_id == HEAPS


def test_no_highlights_when_search_already_fills_the_candidates(fake_llm, monkeypatch):  # noqa: F811
    from app.chat import answer as answer_module

    monkeypatch.setattr(answer_module, "SMALL_SCOPE_CHARS", 0)
    full = (heaps_index().chunks + sorting_index().chunks) * answer_module.CANDIDATES
    monkeypatch.setattr(answer_module, "_search_all", lambda *_a: full[: answer_module.CANDIDATES])
    monkeypatch.setattr(
        answer_module, "_with_highlights", lambda *_a: pytest.fail("highlights not needed")
    )
    fake_llm(
        chat_rerank=answer_module.Rerank(sources=[1]),
        chat_answer=DraftAnswer(grounded=False, answer="No.", citations=[]),
    )
    answer_question(ask("q"), [heaps_index()], None, notes=[HEAPS_NOTE])
