"""Links between key concepts (#173).

Inside one lecture: one cheap model call on the cached lecture text names the links between
the concepts the notes already have. Across lectures: the same concept in an earlier lecture
of the course is found with the chat embeddings (or the same term), with no model call.
Nothing here may fail a lecture: the caller treats any exception as "no graph".
"""

import logging
from collections.abc import Callable, Iterable
from typing import Literal
from uuid import NAMESPACE_URL, UUID, uuid5

from pydantic import BaseModel, Field

from app import llm
from app.chat.embed import Embedder
from app.extract import ExtractionResult
from app.generate.citations import DraftCitation, clean_citation, quote_found
from app.generate.source import source_blocks
from app.llm import LLMRequest, Task, Text
from app.models import ConceptLink, ConceptLinkType, Note
from app.textmatch import fold

log = logging.getLogger(__name__)

GRAPH_VERSION = 1
SAME_AS_SIMILARITY = 0.9  # cosine, on normalised vectors
MAX_LINKS_PER_CONCEPT = 3

# --- what the model returns ----------------------------------------------------------------


class DraftLink(BaseModel):
    from_id: str = Field(description="id of a key concept from the list")
    to_id: str = Field(description="id of another key concept from the list")
    type: Literal["prerequisite", "related", "part_of"] = Field(
        description="prerequisite: from must be understood before to; part_of: from is a "
        "component of to; related: closely connected, neither of the above"
    )
    evidence: DraftCitation | None = Field(
        description="Where the lecture shows this link, with a short verbatim quote, or null"
    )


class DraftLinks(BaseModel):
    links: list[DraftLink]


# --- stored per lecture --------------------------------------------------------------------


class ConceptVector(BaseModel):
    id: str
    term: str
    vector: list[float] | None = None


class LectureGraph(BaseModel):
    """What the worker stores per lecture: its outgoing links and its concepts' vectors."""

    version: int = GRAPH_VERSION
    links: list[ConceptLink]
    concepts: list[ConceptVector]


EarlierConcepts = Iterable[tuple[UUID, list[ConceptVector]]]


def link_id(link: ConceptLink) -> UUID:
    """Stable id, so reprocessing produces the same rows (idempotent upserts)."""
    key = "|".join(
        [
            str(link.from_lecture_id),
            link.from_concept_id,
            str(link.to_lecture_id),
            link.to_concept_id,
            link.type.value,
        ]
    )
    return uuid5(NAMESPACE_URL, f"concept-link:{key}")


def _task(note: Note) -> str:
    lines = [f"- {k.id}: {k.term}: {k.explanation}" for k in note.content.key_concepts]
    return (
        "Below are the key concepts of this lecture, with ids. Name the links between them that "
        "the lecture itself supports: prerequisite (from must be understood before to), "
        "part_of (from is a component of to) or related (closely connected). Use only these "
        "ids, never link a concept to itself, and leave out weak or guessed links. Give each "
        f"concept at most {MAX_LINKS_PER_CONCEPT} links. When the lecture states the link, add "
        "evidence with a short verbatim quote and its slide or time.\n\n" + "\n".join(lines)
    )


def links_request(extraction: ExtractionResult, note: Note) -> LLMRequest:
    blocks = source_blocks(extraction)
    return LLMRequest(
        task=Task.CONCEPT_LINKS,
        content=[*blocks, Text(_task(note))],
        output=DraftLinks,
        effort="low",
        max_tokens=4000,
        cache_prefix=len(blocks),
    )


def clean_links(
    draft: DraftLinks, extraction: ExtractionResult, note: Note, course_id: UUID
) -> list[ConceptLink]:
    """Keep links between known, different concepts; one per pair; evidence only if found."""
    known = {k.id for k in note.content.key_concepts}
    lecture = note.lecture_id
    seen: set[frozenset[str]] = set()
    per_concept: dict[str, int] = {}
    links: list[ConceptLink] = []
    for d in draft.links:
        if d.from_id not in known or d.to_id not in known or d.from_id == d.to_id:
            continue
        pair = frozenset((d.from_id, d.to_id))
        if pair in seen:
            continue
        if any(per_concept.get(c, 0) >= MAX_LINKS_PER_CONCEPT for c in pair):
            continue
        evidence = clean_citation(d.evidence, extraction, lecture) if d.evidence else None
        if evidence is not None and not (evidence.quote and quote_found(evidence, extraction)):
            evidence = None
        link = ConceptLink(
            id=UUID(int=0),
            course_id=course_id,
            from_lecture_id=lecture,
            from_concept_id=d.from_id,
            to_lecture_id=lecture,
            to_concept_id=d.to_id,
            type=ConceptLinkType(d.type),
            evidence=evidence,
        )
        links.append(link.model_copy(update={"id": link_id(link)}))
        seen.add(pair)
        for c in pair:
            per_concept[c] = per_concept.get(c, 0) + 1
    return links


def concept_vectors(note: Note, embedder: Embedder | None) -> list[ConceptVector]:
    concepts = note.content.key_concepts
    vectors: list[list[float] | None] = [None] * len(concepts)
    if embedder is not None and concepts:
        try:
            vectors = embedder.embed([f"{k.term}: {k.explanation}" for k in concepts], query=False)
        except Exception as exc:  # embeddings are optional: fall back to same-term matches
            log.warning("Concept embeddings failed: %s", exc)
    return [
        ConceptVector(id=k.id, term=k.term, vector=v)
        for k, v in zip(concepts, vectors, strict=True)
    ]


def _cosine(a: list[float], b: list[float]) -> float:
    return sum(x * y for x, y in zip(a, b, strict=True))


def same_as_links(
    lecture_id: UUID,
    course_id: UUID,
    concepts: list[ConceptVector],
    earlier: EarlierConcepts,
) -> list[ConceptLink]:
    """Each concept -> its best match in an earlier lecture (same term, or very similar)."""
    candidates = [(lid, c) for lid, cs in earlier if lid != lecture_id for c in cs]
    links: list[ConceptLink] = []
    for concept in concepts:
        best, best_score = None, SAME_AS_SIMILARITY
        for lid, other in candidates:
            if fold(other.term) == fold(concept.term):
                score = 1.0
            elif concept.vector and other.vector and len(concept.vector) == len(other.vector):
                score = _cosine(concept.vector, other.vector)
            else:
                continue
            if score >= best_score:
                best, best_score = (lid, other), score
        if best is None:
            continue
        link = ConceptLink(
            id=UUID(int=0),
            course_id=course_id,
            from_lecture_id=lecture_id,
            from_concept_id=concept.id,
            to_lecture_id=best[0],
            to_concept_id=best[1].id,
            type=ConceptLinkType.SAME_AS,
        )
        links.append(link.model_copy(update={"id": link_id(link)}))
    return links


def build_lecture_graph(
    extraction: ExtractionResult,
    note: Note,
    course_id: UUID,
    embedder: Embedder | None,
    earlier: Callable[[], EarlierConcepts],
) -> LectureGraph:
    """Links inside the lecture (one model call) plus same-as links to earlier lectures."""
    within: list[ConceptLink] = []
    if len(note.content.key_concepts) >= 2:
        result = llm.generate(links_request(extraction, note), extraction=extraction)
        within = clean_links(result.output, extraction, note, course_id)
    concepts = concept_vectors(note, embedder)
    across = same_as_links(note.lecture_id, course_id, concepts, earlier())
    return LectureGraph(links=within + across, concepts=concepts)
