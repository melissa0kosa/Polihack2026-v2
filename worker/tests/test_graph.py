"""Knowledge graph links (#173): cleanup, same-as matching across lectures, storage, API."""

from datetime import UTC, datetime
from types import SimpleNamespace
from uuid import uuid4

from app.extract import ExtractedSlide, ExtractionResult, SourceKind
from app.generate.citations import DraftCitation
from app.graph import links as graph_links
from app.graph.links import (
    ConceptVector,
    DraftLink,
    DraftLinks,
    build_lecture_graph,
    clean_links,
    same_as_links,
)
from app.models import (
    Citation,
    ConceptLinkType,
    KeyConcept,
    Note,
    NoteContent,
    NoteSummary,
)

LECTURE, COURSE = uuid4(), uuid4()


def slides() -> ExtractionResult:
    return ExtractionResult(
        kind=SourceKind.SLIDES,
        slides=[
            ExtractedSlide(slide=1, text="A heap is a complete binary tree."),
            ExtractedSlide(slide=2, text="Insert uses sift-up, which needs the heap property."),
        ],
    )


def note(*terms: str, lecture=LECTURE) -> Note:
    c = [Citation(lecture_id=lecture, slide=1)]
    return Note(
        id=uuid4(),
        lecture_id=lecture,
        language="en",
        content=NoteContent(
            summary=NoteSummary(text="Heaps.", citations=c),
            sections=[],
            key_concepts=[
                KeyConcept(id=f"k{i}", term=t, explanation=f"About {t}.", citations=c)
                for i, t in enumerate(terms, 1)
            ],
            glossary=[],
            exam_topics=[],
        ),
        verified=True,
        model="test",
        generated_at=datetime.now(UTC),
    )


def link(a, b, kind="prerequisite", evidence=None):
    return DraftLink(from_id=a, to_id=b, type=kind, evidence=evidence)


def test_only_links_between_known_different_concepts_are_kept():
    n = note("Heap property", "Sift-up", "Insert")
    draft = DraftLinks(
        links=[
            link("k1", "k2"),
            link("k2", "k1", "related"),  # same pair again
            link("k1", "k1"),  # self link
            link("k1", "k9"),  # unknown id
            link("k2", "k3", "part_of"),
        ]
    )
    links = clean_links(draft, slides(), n, COURSE)
    assert [(x.from_concept_id, x.to_concept_id, x.type) for x in links] == [
        ("k1", "k2", ConceptLinkType.PREREQUISITE),
        ("k2", "k3", ConceptLinkType.PART_OF),
    ]
    assert all(x.from_lecture_id == x.to_lecture_id == LECTURE for x in links)
    assert all(x.course_id == COURSE for x in links)


def test_ids_are_stable_so_reprocessing_upserts_the_same_rows():
    n = note("A", "B")
    first = clean_links(DraftLinks(links=[link("k1", "k2")]), slides(), n, COURSE)
    again = clean_links(DraftLinks(links=[link("k1", "k2")]), slides(), n, COURSE)
    assert first[0].id == again[0].id
    other = clean_links(DraftLinks(links=[link("k1", "k2", "related")]), slides(), n, COURSE)
    assert other[0].id != first[0].id


def test_evidence_is_kept_only_when_the_quote_is_on_the_slide():
    n = note("Heap property", "Sift-up")
    real = DraftCitation(slide=2, start_sec=None, end_sec=None, quote="needs the heap property")
    fake = DraftCitation(slide=2, start_sec=None, end_sec=None, quote="never said this")
    wrong_slide = DraftCitation(slide=9, start_sec=None, end_sec=None, quote="heap")
    kept = clean_links(DraftLinks(links=[link("k1", "k2", evidence=real)]), slides(), n, COURSE)
    assert kept[0].evidence is not None and kept[0].evidence.slide == 2
    for bad in (fake, wrong_slide):
        out = clean_links(DraftLinks(links=[link("k1", "k2", evidence=bad)]), slides(), n, COURSE)
        assert len(out) == 1 and out[0].evidence is None


def test_each_concept_gets_at_most_three_links():
    n = note(*"ABCDEF")
    draft = DraftLinks(links=[link("k1", f"k{i}", "related") for i in range(2, 7)])
    assert len(clean_links(draft, slides(), n, COURSE)) == 3


def test_same_as_by_term_or_similar_vector_best_match_only():
    earlier_lecture, other_lecture = uuid4(), uuid4()
    mine = [
        ConceptVector(id="k1", term="Eigenvalue", vector=[1.0, 0.0]),
        ConceptVector(id="k2", term="Determinant", vector=[0.0, 1.0]),
        ConceptVector(id="k3", term="Trace", vector=None),
    ]
    earlier = [
        (earlier_lecture, [ConceptVector(id="k4", term="EIGENVALUE ", vector=[0.7071, 0.7071])]),
        (
            other_lecture,
            [
                ConceptVector(id="k1", term="Det.", vector=[0.6, 0.8]),  # 0.8: too far
                ConceptVector(id="k2", term="Determinantul", vector=[0.05, 0.9987]),
            ],
        ),
        (LECTURE, [ConceptVector(id="k1", term="Eigenvalue", vector=[1.0, 0.0])]),  # itself
    ]
    links = same_as_links(LECTURE, COURSE, mine, earlier)
    got = {(x.from_concept_id, x.to_lecture_id, x.to_concept_id) for x in links}
    assert got == {("k1", earlier_lecture, "k4"), ("k2", other_lecture, "k2")}
    assert all(x.type == ConceptLinkType.SAME_AS for x in links)


class FakeEmbedder:
    model = "fake"

    def __init__(self, fail=False):
        self.fail = fail

    def embed(self, texts, *, query):
        if self.fail:
            raise RuntimeError("down")
        return [[1.0, 0.0] if "Heap" in t else [0.0, 1.0] for t in texts]


def test_build_makes_one_model_call_and_adds_cross_lecture_links(monkeypatch):
    calls = []

    def fake_generate(request, **kw):
        calls.append(request)
        return SimpleNamespace(output=DraftLinks(links=[link("k1", "k2")]))

    monkeypatch.setattr(graph_links.llm, "generate", fake_generate)
    earlier_lecture = uuid4()
    earlier = [(earlier_lecture, [ConceptVector(id="k7", term="Heaps", vector=[1.0, 0.0])])]
    graph = build_lecture_graph(
        slides(), note("Heap", "Sift-up"), COURSE, FakeEmbedder(), lambda: earlier
    )
    assert len(calls) == 1 and calls[0].task.value == "concept_links"
    assert calls[0].cache_prefix == len(calls[0].content) - 1  # lecture source is cached
    kinds = sorted(x.type.value for x in graph.links)
    assert kinds == ["prerequisite", "same_as"]
    assert [c.vector for c in graph.concepts] == [[1.0, 0.0], [0.0, 1.0]]


def test_single_concept_needs_no_model_call_and_embeddings_are_optional(monkeypatch):
    monkeypatch.setattr(
        graph_links.llm, "generate", lambda *a, **k: (_ for _ in ()).throw(AssertionError())
    )
    earlier = [(uuid4(), [ConceptVector(id="k3", term="heap", vector=None)])]
    graph = build_lecture_graph(
        slides(), note("Heap"), COURSE, FakeEmbedder(fail=True), lambda: earlier
    )
    assert [c.vector for c in graph.concepts] == [None]
    assert [x.type for x in graph.links] == [ConceptLinkType.SAME_AS]  # same term still matches
