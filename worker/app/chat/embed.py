"""Text embeddings for lecture search (issue #72).

Gemini `gemini-embedding-001` is multilingual, so an English question finds the right
Romanian slide, and it is on the free tier. Vectors are truncated to `EMBEDDING_DIMS`
(Matryoshka embeddings keep most of their quality when shortened) and L2-normalised, so
cosine similarity is a plain dot product.

Without a Gemini key there is no embedder and search falls back to keywords only.
"""

import logging
import math
import time
from typing import Protocol

from google.genai import errors, types

from app.config import settings
from app.llm.providers.gemini import (
    SERVER_BACKOFF,
    TRANSPORT_ERRORS,
    default_client,
    is_closed_client,
)

log = logging.getLogger(__name__)

BATCH = 100  # texts per request (API limit)
MAX_ATTEMPTS = 5
# A question's embedding (chat, a student waiting) tries at most twice and never waits out a
# used-up quota: keyword search answers at once instead (#329). Lecture processing retries.
QUERY_ATTEMPTS = 2


class EmbeddingError(Exception):
    pass


class Embedder(Protocol):
    model: str

    def embed(self, texts: list[str], *, query: bool) -> list[list[float]]: ...


class GeminiEmbedder:
    def __init__(self, client=None, model: str | None = None, dims: int | None = None, sleep=None):
        self._client = client
        self.model = model or settings.embedding_model
        self.dims = dims or settings.embedding_dims
        self._sleep = sleep or time.sleep

    def embed(self, texts: list[str], *, query: bool) -> list[list[float]]:
        if not texts:
            return []
        config = types.EmbedContentConfig(
            task_type="RETRIEVAL_QUERY" if query else "RETRIEVAL_DOCUMENT",
            output_dimensionality=self.dims,
        )
        vectors: list[list[float]] = []
        for start in range(0, len(texts), BATCH):
            batch = texts[start : start + BATCH]
            response = self._call(batch, config, query=query)
            got = [e.values for e in (response.embeddings or [])]
            if len(got) != len(batch) or any(not v for v in got):
                raise EmbeddingError("Gemini returned the wrong number of embeddings.")
            vectors.extend(normalize(v) for v in got)
        return vectors

    def _call(self, batch: list[str], config, *, query: bool = False):
        client = self._client or default_client()
        attempts = QUERY_ATTEMPTS if query else MAX_ATTEMPTS
        for attempt in range(1, attempts + 1):
            last = attempt == attempts
            try:
                return client.models.embed_content(model=self.model, contents=batch, config=config)
            except errors.ClientError as exc:
                if exc.code == 429 and not last and not query:
                    self._sleep(15 * attempt)
                    continue
                raise EmbeddingError(
                    f"Gemini embeddings rejected the request ({exc.code})."
                ) from exc
            except errors.ServerError as exc:
                if not last:
                    self._sleep(SERVER_BACKOFF[min(attempt, len(SERVER_BACKOFF)) - 1])
                    continue
                raise EmbeddingError(f"Gemini embeddings unavailable ({exc.code}).") from exc
            except errors.APIError as exc:
                raise EmbeddingError(f"Gemini embeddings error: {exc}") from exc
            except TRANSPORT_ERRORS as exc:
                if not last:
                    self._sleep(SERVER_BACKOFF[min(attempt, len(SERVER_BACKOFF)) - 1])
                    continue
                raise EmbeddingError("Could not reach Gemini for embeddings.") from exc
            except RuntimeError as exc:  # closed client (#105): rebuild and retry
                if not is_closed_client(exc):
                    raise
                if self._client is None:
                    default_client.cache_clear()
                    client = default_client()
                if not last:
                    continue
                raise EmbeddingError("The Gemini connection was closed.") from exc
        raise EmbeddingError("Embedding request failed.")  # pragma: no cover


def normalize(vector: list[float]) -> list[float]:
    norm = math.sqrt(sum(x * x for x in vector))
    return [x / norm for x in vector] if norm else list(vector)


_embedder: Embedder | None = None
_configured = False


def get_embedder() -> Embedder | None:
    """The configured embedder, or None (keyword search only) without a Gemini key."""
    global _embedder, _configured
    if not _configured:
        _embedder = GeminiEmbedder() if settings.gemini_api_key else None
        _configured = True
    return _embedder


def set_embedder(embedder: Embedder | None) -> None:
    """For tests."""
    global _embedder, _configured
    _embedder, _configured = embedder, True
