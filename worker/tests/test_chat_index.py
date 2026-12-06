"""Lecture chunks, embeddings and hybrid search for chat (issue #72)."""

import hashlib
import math
from types import SimpleNamespace
from uuid import uuid4

import httpx
import pytest
from google.genai import errors as genai_errors

from app.chat import embed as embed_module
from app.chat.chunks import MAX_CHARS, build_chunks
from app.chat.embed import EmbeddingError, GeminiEmbedder, normalize
from app.chat.index import LectureIndex, build_index, search, tokenize
from app.extract.models import ExtractedSlide, ExtractionResult, SourceKind, TranscriptSegment
from app.store import JobStatus, LectureRecord, Store

LECTURE = uuid4()


def slides(*items: tuple[str, str]) -> ExtractionResult:
    return ExtractionResult(
        kind=SourceKind.SLIDES,
        slides=[
            ExtractedSlide(slide=i + 1, text=text, speaker_notes=notes)
            for i, (text, notes) in enumerate(items)
        ],
    )


def recording(*segments: tuple[float, float, str]) -> ExtractionResult:
    return ExtractionResult(
        kind=SourceKind.RECORDING,
        segments=[TranscriptSegment(start_sec=a, end_sec=b, text=t) for a, b, t in segments],
        duration_sec=segments[-1][1],
    )


class FakeEmbedder:
    """Bag-of-words vectors with a tiny "translation" table, so a cross-language query
    can match without keywords in common."""

    model = "fake-embed"
    SYNONYMS = {"eigenvalue": "valoare", "eigenvalues": "valori", "matrix": "matrice"}

    def __init__(self, fail: bool = False):
        self.fail = fail
        self.calls: list[tuple[int, bool]] = []

    def embed(self, texts, *, query):
        self.calls.append((len(texts), query))
        if self.fail:
            raise EmbeddingError("down")
        return [self._vector(t) for t in texts]

    def _vector(self, text):
        vector = [0.0] * 64
        for token in tokenize(text):
            token = self.SYNONYMS.get(token, token)
            vector[int(hashlib.md5(token.encode()).hexdigest(), 16) % 64] += 1
        return normalize(vector)


# --- chunks --------------------------------------------------------------------------------


def test_slide_chunks_keep_slide_numbers_notes_and_labels():
    chunks = build_chunks(
        slides(
            ("Heaps", ""),  # too short: skipped
            ("A binary heap is a complete binary tree", "Remember: insert is O(log n)"),
            ("Build heap runs in linear time O(n)", ""),
        ),
        LECTURE,
        "Lecture 7 - Heaps",
    )
    assert [c.slide for c in chunks] == [2, 3]
    assert "Speaker notes: Remember" in chunks[0].text
    assert chunks[0].label == "Lecture 7 - Heaps, slide 2"
    assert chunks[0].embedding_text().startswith("Lecture 7 - Heaps, slide 2\n")
    assert chunks[0].id == f"{LECTURE}:0" and chunks[0].start_sec is None


def test_animation_builds_become_one_chunk_citing_the_last_slide():
    chunks = build_chunks(
        slides(
            ("Deadlock conditions: mutual exclusion", ""),
            ("Deadlock conditions: mutual exclusion, hold and wait", ""),
        ),
        LECTURE,
        "OS",
    )
    assert len(chunks) == 1 and chunks[0].slide == 2


def test_long_slides_are_split():
    long_text = "\n".join(f"line {i} " + "x" * 90 for i in range(60))
    chunks = build_chunks(slides((long_text, "")), LECTURE, "T")
    assert len(chunks) > 1
    assert all(len(c.text) <= MAX_CHARS for c in chunks)
    assert {c.slide for c in chunks} == {1}


def test_recording_chunks_are_time_windows():
    segments = [
        (i * 20.0, i * 20.0 + 20, f"sentence number {i} about deadlocks") for i in range(12)
    ]
    chunks = build_chunks(recording(*segments), LECTURE, "OS lecture 5")
    assert len(chunks) >= 2
    assert chunks[0].start_sec == 0 and chunks[0].end_sec <= 100
    assert all(c.end_sec - c.start_sec <= 110 for c in chunks)
    assert chunks[1].start_sec == chunks[0].end_sec
    assert chunks[0].label.startswith("OS lecture 5, 0:00–")
    assert chunks[0].slide is None


def test_empty_sources_give_no_chunks():
    assert build_chunks(slides(), LECTURE, "T") == []
    assert build_chunks(recording((0, 1, "  ")), LECTURE, "T") == []


# --- search --------------------------------------------------------------------------------


def course_indexes(embedder=None):
    ro = build_index(
        slides(
            ("Valori și vectori proprii: A·v = λ·v pentru v ≠ 0", "Vectorul zero nu este propriu"),
            ("Polinomul caracteristic det(A − λI) = 0 pentru matrice pătratică", ""),
        ),
        uuid4(),
        "Curs 9 - Valori proprii",
        embedder,
    )
    en = build_index(
        slides(
            ("A binary heap stores the minimum at the root", ""),
            ("Deadlock prevention breaks one of the four necessary conditions", ""),
        ),
        uuid4(),
        "Lecture 7",
        embedder,
    )
    return [ro, en]


def test_keyword_search_folds_accents_and_ignores_stopwords():
    indexes = course_indexes()
    assert tokenize("Matrice PĂTRATICĂ și the λ") == ["matrice", "patratica", "λ"]
    hits = search(indexes, "patratica polinomul", embedder=None, k=3)
    assert hits[0].slide == 2 and "Polinomul" in hits[0].text
    assert search(indexes, "the and of", embedder=None) == []  # only stopwords
    assert search(indexes, "", embedder=None) == []
    assert search([], "heap", embedder=None) == []


def test_meaning_search_finds_the_romanian_slide_for_an_english_question():
    embedder = FakeEmbedder()
    indexes = course_indexes(embedder)
    assert all(index.has_vectors for index in indexes)
    assert embedder.calls[-1] == (2, False)  # documents embedded per lecture, in one batch

    # No keyword overlap with the Romanian slides: only the embeddings can find them.
    hits = search(indexes, "eigenvalues of a matrix", embedder, k=2)
    assert embedder.calls[-1] == (1, True)
    assert hits[0].label.startswith("Curs 9")


def test_hybrid_merges_both_rankings():
    embedder = FakeEmbedder()
    indexes = course_indexes(embedder)
    hits = search(indexes, "deadlock prevention", embedder, k=4)
    assert "Deadlock prevention" in hits[0].text
    assert len(hits) == 4  # dense ranking brings in the rest


def test_embedding_failures_degrade_to_keywords():
    failing = FakeEmbedder(fail=True)
    indexes = course_indexes(failing)
    assert not any(index.has_vectors for index in indexes)
    assert search(indexes, "binary heap", failing)[0].text.startswith("A binary heap")

    # Index built with another model: its vectors are not comparable, keywords only.
    other = FakeEmbedder()
    other.model = "other-model"
    indexes = course_indexes(FakeEmbedder())
    assert search(indexes, "binary heap", other)[0].text.startswith("A binary heap")
    assert other.calls == []


def test_index_round_trips_through_the_store(tmp_path):
    store = Store(tmp_path)
    user, course = uuid4(), uuid4()
    index = course_indexes(FakeEmbedder())[0]
    record = LectureRecord(
        id=index.lecture_id,
        user_id=user,
        course_id=course,
        title="Curs 9",
        order_index=8,
        output_language="en",
        requested_source_language="auto",
        job_id=uuid4(),
        status=JobStatus.PROCESSING,
    )
    store.start_lecture(record)
    from tests.test_api import fake_note  # contract-valid note helper

    assert store.save_results(record, fake_note(record.id), [], [], index=index)
    loaded = store.get_index(user, record.id)
    assert isinstance(loaded, LectureIndex) and loaded.chunks == index.chunks
    assert store.course_lectures(user, course) == [record]
    assert store.course_lectures(user, uuid4()) == []
    assert store.get_index(uuid4(), record.id) is None  # other users can't see it

    store.start_lecture(record)  # re-upload clears the old index
    assert store.get_index(user, record.id) is None


# --- Gemini embedder -----------------------------------------------------------------------


class FakeGenai:
    def __init__(self, *responses):
        self.responses = list(responses)
        self.calls = []
        self.models = SimpleNamespace(embed_content=self._embed)

    def _embed(self, **kwargs):
        self.calls.append(kwargs)
        item = self.responses.pop(0)
        if isinstance(item, Exception):
            raise item
        if callable(item):
            return item(kwargs)
        return item


def vectors_for(kwargs):
    return SimpleNamespace(
        embeddings=[SimpleNamespace(values=[3.0, 4.0]) for _ in kwargs["contents"]]
    )


def test_gemini_embedder_batches_normalises_and_sets_task_type():
    client = FakeGenai(vectors_for, vectors_for)
    embedder = GeminiEmbedder(client, model="m", dims=2)
    out = embedder.embed([f"t{i}" for i in range(embed_module.BATCH + 1)], query=False)
    assert len(out) == embed_module.BATCH + 1
    assert out[0] == [0.6, 0.8] and math.isclose(sum(x * x for x in out[0]), 1.0)
    assert [len(c["contents"]) for c in client.calls] == [embed_module.BATCH, 1]
    assert client.calls[0]["config"].task_type == "RETRIEVAL_DOCUMENT"
    assert client.calls[0]["config"].output_dimensionality == 2

    GeminiEmbedder(FakeGenai(vectors_for), model="m", dims=2).embed(["q"], query=True)
    assert embedder.embed([], query=True) == []


def test_gemini_embedder_retries_then_raises_embedding_error():
    overloaded = genai_errors.ServerError(503, {"error": {"message": "overloaded"}})
    sleeps = []
    client = FakeGenai(overloaded, httpx.ConnectError("down"), vectors_for)
    GeminiEmbedder(client, model="m", dims=2, sleep=sleeps.append).embed(["a"], query=False)
    assert sleeps == [5, 15]

    bad = genai_errors.ClientError(400, {"error": {"message": "bad"}})
    with pytest.raises(EmbeddingError, match="400"):
        GeminiEmbedder(FakeGenai(bad), model="m", dims=2).embed(["a"], query=True)

    short = SimpleNamespace(embeddings=[])
    with pytest.raises(EmbeddingError, match="wrong number"):
        GeminiEmbedder(FakeGenai(short), model="m", dims=2).embed(["a"], query=True)


def test_a_question_does_not_wait_out_a_used_up_quota():
    """#329: chat must answer within its deadline; keyword search takes over."""
    quota = genai_errors.ClientError(429, {"error": {"message": "quota"}})
    sleeps = []
    client = FakeGenai(quota, vectors_for)
    with pytest.raises(EmbeddingError, match="429"):
        GeminiEmbedder(client, model="m", dims=2, sleep=sleeps.append).embed(["q"], query=True)
    assert sleeps == [] and len(client.calls) == 1

    # A server error is tried once more, then given up.
    overloaded = genai_errors.ServerError(503, {"error": {"message": "overloaded"}})
    client = FakeGenai(overloaded, overloaded, vectors_for)
    with pytest.raises(EmbeddingError, match="503"):
        GeminiEmbedder(client, model="m", dims=2, sleep=sleeps.append).embed(["q"], query=True)
    assert len(client.calls) == 2

    # Processing a lecture still waits for the quota.
    waits = []
    client = FakeGenai(quota, vectors_for)
    out = GeminiEmbedder(client, model="m", dims=2, sleep=waits.append).embed(["d"], query=False)
    assert out == [[0.6, 0.8]] and waits == [15]


def test_gemini_embedder_rebuilds_a_closed_client(monkeypatch):
    from app.config import settings
    from app.llm.providers import gemini as gemini_module

    closed = RuntimeError("Cannot send a request, as the client has been closed.")
    built = []

    def make_client(api_key):
        built.append(FakeGenai(closed) if not built else FakeGenai(vectors_for))
        return built[-1]

    monkeypatch.setattr(settings, "gemini_api_key", "test-key")
    monkeypatch.setattr(gemini_module.genai, "Client", make_client)
    gemini_module.default_client.cache_clear()
    try:
        out = GeminiEmbedder(model="m", dims=2, sleep=lambda s: None).embed(["a"], query=True)
    finally:
        gemini_module.default_client.cache_clear()
    assert out == [[0.6, 0.8]] and len(built) == 2
