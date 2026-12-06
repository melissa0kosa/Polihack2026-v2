"""The knowledge graph in chat (contracts v11 `builds_on`, issue #313).

The course's concept links (#173) say which key concepts build on which. For the sources a
chat answer is written from, this module finds the concepts those sources teach (a key
concept whose citation points into the source), follows their links to the concepts they
build on, and returns those, with the lecture passages that teach them so the model can
explain the foundation too.

Pure lookups on data the worker already stores (notes and concept links): no model call,
and never an error: a course without links just has no foundations.
"""

from dataclasses import dataclass, field
from uuid import UUID

from pydantic import BaseModel

from app.chat.chunks import Chunk
from app.models import Citation, ConceptLink, ConceptLinkType, Note

MAX_FOUNDATIONS = 3  # contracts v11: 0-3 items
MAX_EXTRA_SOURCES = 2  # foundation passages added to the model's context

# Strongest reason first: what must be understood before, then the bigger whole, then the
# same idea taught earlier.
RANK = {ConceptLinkType.PREREQUISITE: 0, ConceptLinkType.PART_OF: 1, ConceptLinkType.SAME_AS: 2}

ConceptKey = tuple[UUID, str]  # (lecture_id, key concept id)


class BuildsOn(BaseModel):
    """One `builds_on` item of the chat response (contracts §3.3, v11)."""

    lecture_id: UUID
    concept_id: str
    term: str
    link: ConceptLinkType


@dataclass
class Foundation:
    item: BuildsOn
    via: ConceptKey  # the concept in the sources that builds on it
    citations: list[Citation] = field(default_factory=list)


@dataclass
class CourseGraph:
    """The course's key concepts and their links, from the stored notes and graphs."""

    terms: dict[ConceptKey, str] = field(default_factory=dict)
    citations: dict[ConceptKey, list[Citation]] = field(default_factory=dict)
    links: list[ConceptLink] = field(default_factory=list)

    @classmethod
    def build(cls, notes: list[Note], links: list[ConceptLink]) -> "CourseGraph":
        graph = cls()
        for note in notes:
            for concept in note.content.key_concepts:
                key = (note.lecture_id, concept.id)
                graph.terms[key] = concept.term
                graph.citations[key] = list(concept.citations)
        # Links to a concept a lecture's current note no longer has are skipped (#173).
        graph.links = [
            link
            for link in links
            if (link.from_lecture_id, link.from_concept_id) in graph.terms
            and (link.to_lecture_id, link.to_concept_id) in graph.terms
        ]
        return graph

    @property
    def empty(self) -> bool:
        return not self.links

    def taught_in(self, chunks: list[Chunk]) -> list[ConceptKey]:
        """Concepts whose citations point into one of `chunks`, in chunk order."""
        found: list[ConceptKey] = []
        for chunk in chunks:
            for key, citations in self.citations.items():
                if (
                    key not in found
                    and key[0] == chunk.lecture_id
                    and points_into(citations, chunk)
                ):
                    found.append(key)
        return found

    def foundations(self, concepts: list[ConceptKey]) -> list[Foundation]:
        """What `concepts` build on, strongest link first, at most MAX_FOUNDATIONS.

        A foundation is listed even when it is one of `concepts` too (e.g. the answer cites
        both build_heap and the sift down it builds on): it is still what to know first.
        """
        best: dict[ConceptKey, tuple[tuple[int, int], Foundation]] = {}
        for position, concept in enumerate(concepts):
            for link, target in self._builds_on(concept):
                if target == concept:
                    continue
                rank = (RANK[link.type], position)
                if target in best and best[target][0] <= rank:
                    continue
                item = BuildsOn(
                    lecture_id=target[0],
                    concept_id=target[1],
                    term=self.terms[target],
                    link=link.type,
                )
                best[target] = (rank, Foundation(item, concept, self.citations.get(target, [])))
        ordered = sorted(best.values(), key=lambda pair: pair[0])
        return [foundation for _rank, foundation in ordered][:MAX_FOUNDATIONS]

    def _builds_on(self, concept: ConceptKey):
        """(link, concept it builds on) for each link of `concept` that points to a foundation.

        prerequisite: `from` must be understood before `to`, so `to` builds on `from`.
        part_of: `from` is a part of `to`, so `from` builds on the bigger `to`.
        same_as: `from` (newer lecture) is the same concept as `to` (earlier lecture).
        """
        for link in self.links:
            source = (link.from_lecture_id, link.from_concept_id)
            target = (link.to_lecture_id, link.to_concept_id)
            if link.type == ConceptLinkType.PREREQUISITE and target == concept:
                yield link, source
            elif link.type in (ConceptLinkType.PART_OF, ConceptLinkType.SAME_AS) and (
                source == concept
            ):
                yield link, target


def source_chunks(foundation: Foundation, chunks: list[Chunk]) -> list[Chunk]:
    """The chunks that teach a foundation concept (its citations point into them)."""
    return [
        chunk
        for chunk in chunks
        if chunk.lecture_id == foundation.item.lecture_id
        and points_into(foundation.citations, chunk)
    ]


def points_into(citations: list[Citation], chunk: Chunk) -> bool:
    """Whether one of `citations` points into `chunk` (same slide, or overlapping time)."""
    for citation in citations:
        if citation.lecture_id != chunk.lecture_id:
            continue
        if citation.slide is not None and chunk.slide is not None:
            if citation.slide == chunk.slide:
                return True
        elif citation.start_sec is not None and chunk.start_sec is not None:
            # Overlapping time ranges; a range that only touches a chunk's edge does not count.
            chunk_end = chunk.end_sec if chunk.end_sec is not None else chunk.start_sec
            start = citation.start_sec
            end = citation.end_sec if citation.end_sec is not None else start
            if start == end:
                if chunk.start_sec <= start < chunk_end or start == chunk.start_sec:
                    return True
            elif start < chunk_end and end > chunk.start_sec:
                return True
    return False
