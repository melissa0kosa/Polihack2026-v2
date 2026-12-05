"""Per-lecture search index and hybrid retrieval over a course (issue #72).

Each processed lecture gets an index (its chunks plus their embeddings, when an embedder
is available). A course search ranks chunks two ways and merges them with reciprocal rank
fusion (RRF):

- keywords (BM25, accents folded so "pătratică" matches "patratica"), good for exact
  terms, formulas and names;
- meaning (cosine similarity of embeddings), good for paraphrases and questions asked in
  another language than the lecture.

If embeddings are missing or the embedder fails, search degrades to keywords only.
"""

import logging
import math
import re
import unicodedata
from collections import Counter
from uuid import UUID

from pydantic import BaseModel

from app.chat.chunks import Chunk, build_chunks
from app.chat.embed import Embedder, EmbeddingError
from app.extract.models import ExtractionResult

log = logging.getLogger(__name__)

INDEX_VERSION = 1
RRF_K = 60
BM25_K1, BM25_B = 1.5, 0.75

# Very common English and Romanian words (accents folded), ignored by keyword search.
STOPWORDS = frozenset(
    """a an and are as at be but by can do does for from has have how i if in into is it its
    of on or so than that the their then there these this to was we what when where which
    who why will with you your about between
    al ale ai am ar as au ca care ce cu cum de din do este fi in la lui mai ne nu o pe pentru
    sa se si sunt un una unei unui ca""".split()
)


class LectureIndex(BaseModel):
    version: int = INDEX_VERSION
    lecture_id: UUID
    embedding_model: str | None = None
    chunks: list[Chunk]
    vectors: list[list[float]] | None = None  # parallel to chunks, L2-normalised

    @property
    def has_vectors(self) -> bool:
        return bool(self.vectors) and len(self.vectors) == len(self.chunks)


def build_index(
    extraction: ExtractionResult, lecture_id: UUID, title: str, embedder: Embedder | None
) -> LectureIndex:
    """Never raises for embedding problems: the index is then keyword-only."""
    chunks = build_chunks(extraction, lecture_id, title)
    index = LectureIndex(lecture_id=lecture_id, chunks=chunks)
    if embedder is None or not chunks:
        return index
    try:
        index.vectors = embedder.embed([c.embedding_text() for c in chunks], query=False)
        index.embedding_model = embedder.model
    except EmbeddingError as exc:
        log.warning("Lecture %s: embeddings failed (%s); keyword search only", lecture_id, exc)
    return index


def search(
    indexes: list[LectureIndex], query: str, embedder: Embedder | None, k: int = 8
) -> list[Chunk]:
    """The `k` most relevant chunks across `indexes`, best first."""
    chunks = [c for index in indexes for c in index.chunks]
    if not chunks or not query.strip():
        return []

    rankings = [_bm25_ranking(chunks, query)]
    dense = _dense_ranking(indexes, query, embedder)
    if dense:
        rankings.append(dense)

    scores: dict[int, float] = {}
    for ranking in rankings:
        for rank, i in enumerate(ranking):
            scores[i] = scores.get(i, 0.0) + 1.0 / (RRF_K + rank + 1)
    best = sorted(scores, key=lambda i: (-scores[i], i))[:k]
    return [chunks[i] for i in best]


# --- keywords --------------------------------------------------------------------------


def tokenize(text: str) -> list[str]:
    folded = unicodedata.normalize("NFKD", text.lower())
    folded = "".join(ch for ch in folded if not unicodedata.combining(ch))
    return [
        t
        for t in re.findall(r"\w+", folded)
        if t not in STOPWORDS and (len(t) > 1 or t.isdigit() or not t.isascii())
    ]


def _bm25_ranking(chunks: list[Chunk], query: str) -> list[int]:
    """Chunk positions with a positive BM25 score, best first."""
    terms = set(tokenize(query))
    if not terms:
        return []
    docs = [Counter(tokenize(c.embedding_text())) for c in chunks]
    n = len(docs)
    avg_len = sum(sum(d.values()) for d in docs) / n or 1.0
    df = {t: sum(1 for d in docs if t in d) for t in terms}
    scored = []
    for i, doc in enumerate(docs):
        length = sum(doc.values())
        score = 0.0
        for t in terms:
            tf = doc.get(t, 0)
            if not tf:
                continue
            idf = math.log(1 + (n - df[t] + 0.5) / (df[t] + 0.5))
            score += (
                idf * tf * (BM25_K1 + 1) / (tf + BM25_K1 * (1 - BM25_B + BM25_B * length / avg_len))
            )
        if score > 0:
            scored.append((score, i))
    return [i for _score, i in sorted(scored, key=lambda s: (-s[0], s[1]))]


# --- meaning ---------------------------------------------------------------------------


def _dense_ranking(indexes: list[LectureIndex], query: str, embedder: Embedder | None) -> list[int]:
    if embedder is None:
        return []
    usable = {
        i
        for i, index in enumerate(indexes)
        if index.has_vectors and index.embedding_model == embedder.model
    }
    if not usable:
        return []
    try:
        (q,) = embedder.embed([query], query=True)
    except EmbeddingError as exc:
        log.warning("Query embedding failed (%s); keyword search only", exc)
        return []
    scored = []
    position = 0
    for i, index in enumerate(indexes):
        for j, _chunk in enumerate(index.chunks):
            if i in usable:
                vector = index.vectors[j]
                scored.append((sum(a * b for a, b in zip(q, vector, strict=False)), position))
            position += 1
    return [p for _score, p in sorted(scored, key=lambda s: (-s[0], s[1]))]
