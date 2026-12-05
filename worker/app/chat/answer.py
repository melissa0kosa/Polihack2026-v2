"""Chat with lectures: answer a question from the user's own lectures (contracts §3.3, #72).

1. Follow-up questions are rewritten as stand-alone questions plus search phrasings
   (cheap tier). The first question of a chat skips this step.
2. Small scope (about one lecture): the model reads every chunk. Large scope: hybrid
   search per phrasing, fused, then the cheap tier reranks the candidates down to the
   best few.
3. The answer (standard tier) uses only those chunks, numbered 1..N in the prompt, and
   cites them with [n] markers. The model never sees internal chunk ids, so it cannot
   echo them into the answer.
4. Every citation is checked: its source number must exist and its quote must really be
   in that source. Invalid ones are dropped and the markers renumbered 1, 2, 3 in reading
   order. If a "grounded" answer is left without any valid citation, the router retries
   once on the premium tier; if that fails too, the answer is replaced by "no source
   found" rather than shown unverified.
"""

import logging
import re
import unicodedata
from typing import Literal
from uuid import UUID

from pydantic import BaseModel, Field, field_validator

from app import llm
from app.chat.chunks import Chunk
from app.chat.embed import Embedder
from app.chat.index import RRF_K, LectureIndex, search
from app.llm import GenerationError, LLMRequest, Task, Text
from app.models import Citation

log = logging.getLogger(__name__)

SMALL_SCOPE_CHARS = 60_000  # ~15k tokens: read everything instead of searching
CANDIDATES = 20  # search results passed to the reranker
CONTEXT_CHUNKS = 8  # chunks the answer is written from
MAX_QUOTE = 200  # contracts §2.4


# --- contract shapes (§3.3) ------------------------------------------------------------


class ChatMessage(BaseModel):
    role: Literal["user", "assistant"]
    content: str = Field(min_length=1, max_length=4000)


class ChatRequest(BaseModel):
    messages: list[ChatMessage] = Field(min_length=1, max_length=12)
    lecture_ids: list[UUID] | None = Field(default=None, max_length=100)
    output_language: str = Field(default="en", min_length=2, max_length=35)

    @field_validator("messages")
    @classmethod
    def last_is_user(cls, messages: list[ChatMessage]) -> list[ChatMessage]:
        if messages[-1].role != "user":
            raise ValueError("the last message must be from the user")
        return messages


class ChatResponse(BaseModel):
    answer: str
    citations: list[Citation]
    grounded: bool
    model: str


# --- model outputs -----------------------------------------------------------------------


class Rewrite(BaseModel):
    question: str = Field(description="The user's last question, rewritten to stand alone.")
    search_queries: list[str] = Field(
        description="1-3 short search phrasings; include one in the lecture's language "
        "if it differs from the question's."
    )


class Rerank(BaseModel):
    sources: list[int] = Field(description="Numbers of the most relevant sources, best first.")


class DraftCitation(BaseModel):
    source: int = Field(description="The source number n, as cited with [n] in the answer.")
    quote: str = Field(description="Short verbatim excerpt from that chunk, max 200 chars.")


class DraftAnswer(BaseModel):
    grounded: bool = Field(description="False if the sources do not answer the question.")
    answer: str = Field(description="Markdown answer with [n] citation markers.")
    citations: list[DraftCitation]


# --- pipeline ----------------------------------------------------------------------------


def answer_question(
    chat: ChatRequest, indexes: list[LectureIndex], embedder: Embedder | None
) -> ChatResponse:
    """Raises GenerationError when the answer model is unavailable after retries."""
    question = chat.messages[-1].content
    standalone, queries = question, [question]
    if len(chat.messages) > 1:
        standalone, queries = _rewrite(chat.messages)

    chunks = [c for index in indexes for c in index.chunks]
    if sum(len(c.text) for c in chunks) <= SMALL_SCOPE_CHARS:
        context = chunks  # read everything, in lecture order
    else:
        candidates = _search_all(indexes, queries, embedder)
        context = _rerank(standalone, candidates)

    if not context:
        return ChatResponse(
            answer=_not_covered(chat.output_language), citations=[], grounded=False, model=""
        )

    sources = dict(enumerate(context, start=1))
    result = llm.generate(_answer_request(chat, standalone, sources), gate=_answer_gate(sources))
    return _finish(result.output, sources, result.model, chat.output_language)


def _rewrite(messages: list[ChatMessage]) -> tuple[str, list[str]]:
    history = "\n".join(f"{m.role}: {m.content}" for m in messages[-7:])
    request = LLMRequest(
        task=Task.CHAT_REWRITE,
        content=[
            Text(
                "Rewrite the user's LAST message as a question that can be understood without "
                "the conversation, and give 1-3 short search phrasings for it.\n\n"
                f"Conversation:\n{history}"
            )
        ],
        output=Rewrite,
        effort="low",
        max_tokens=600,
    )
    try:
        out: Rewrite = llm.generate(request).output
    except GenerationError as exc:
        log.info("Question rewrite failed (%s); using the raw question", exc.message)
        return messages[-1].content, [messages[-1].content]
    queries = [q for q in out.search_queries if q.strip()][:3] or [out.question]
    return out.question or messages[-1].content, [out.question, *queries]


def _search_all(
    indexes: list[LectureIndex], queries: list[str], embedder: Embedder | None
) -> list[Chunk]:
    """Search once per phrasing and fuse the rankings (reciprocal rank fusion)."""
    scores: dict[str, float] = {}
    found: dict[str, Chunk] = {}
    for query in dict.fromkeys(queries):  # unique, in order
        for rank, chunk in enumerate(search(indexes, query, embedder, k=CANDIDATES)):
            found[chunk.id] = chunk
            scores[chunk.id] = scores.get(chunk.id, 0.0) + 1.0 / (RRF_K + rank + 1)
    best = sorted(scores, key=lambda cid: -scores[cid])[:CANDIDATES]
    return [found[cid] for cid in best]


def _rerank(question: str, candidates: list[Chunk]) -> list[Chunk]:
    if len(candidates) <= CONTEXT_CHUNKS:
        return candidates
    listing = "\n\n".join(
        f"Source {n}: {c.label}\n{c.text[:700]}" for n, c in enumerate(candidates, start=1)
    )
    request = LLMRequest(
        task=Task.CHAT_RERANK,
        content=[
            Text(
                f"Question: {question}\n\nPick the at most {CONTEXT_CHUNKS} sources that best "
                "help answer it, best first. Return only source numbers from the list.\n\n"
                + listing
            )
        ],
        output=Rerank,
        effort="low",
        max_tokens=600,
    )
    try:
        picked = [n for n in llm.generate(request).output.sources if 1 <= n <= len(candidates)]
    except GenerationError as exc:
        log.info("Rerank failed (%s); using search order", exc.message)
        picked = []
    chosen = list(dict.fromkeys(picked))[:CONTEXT_CHUNKS]
    return [candidates[n - 1] for n in chosen] or candidates[:CONTEXT_CHUNKS]


def _answer_request(chat: ChatRequest, standalone: str, sources: dict[int, Chunk]) -> LLMRequest:
    listing = "\n\n".join(
        f'<source n="{n}">\n{c.label}\n{c.text}\n</source>' for n, c in sources.items()
    )
    history = "\n".join(f"{m.role}: {m.content}" for m in chat.messages[:-1][-6:])
    task = (
        "Answer the student's question using ONLY the numbered lecture sources above.\n"
        f"- Write the answer in language '{chat.output_language}', whatever the language of "
        "the lectures or the question. Keep technical terms; add the lecture's original term "
        "in brackets when it is in another language.\n"
        "- Cite every claim with [n] right after it, where n is the source number (e.g. [2]). "
        "For each source you cite, add a citation with that number and a short quote copied "
        "exactly from that source. Only plain numbers go inside citation brackets.\n"
        "- If the sources do not answer the question, set grounded=false, say briefly that "
        "the lectures don't cover it (suggest what they do cover if related), and give no "
        "citations. Never answer from general knowledge.\n"
        "- Be concise and clear, like a good tutor: short paragraphs or bullet points.\n"
    )
    content = [Text(f"Lecture sources:\n{listing}")]
    if history:
        content.append(Text(f"Earlier conversation (for context only):\n{history}"))
    content.append(Text(f"{task}\nQuestion: {standalone}"))
    return LLMRequest(
        task=Task.CHAT_ANSWER,
        content=content,
        output=DraftAnswer,
        effort="medium",
        max_tokens=4000,
        cache_prefix=1,
    )


def _answer_gate(sources: dict[int, Chunk]):
    def gate(draft: DraftAnswer) -> str | None:
        if draft.grounded and not _valid_citations(draft, sources):
            return "grounded answer without a single valid citation"
        return None

    return gate


# --- citation checking -------------------------------------------------------------------


def _fold(text: str) -> str:
    text = unicodedata.normalize("NFKD", text.lower())
    text = "".join(ch for ch in text if not unicodedata.combining(ch))
    return " ".join(re.sub(r"[^\w\s]", " ", text).split())


def _quote_in(quote: str, chunk: Chunk) -> bool:
    quote = quote.strip().strip("\"'“”„…").removesuffix("...").strip()
    folded = _fold(quote)
    if len(folded) < 3:
        return False
    return folded in _fold(chunk.text)


def _valid_citations(draft: DraftAnswer, sources: dict[int, Chunk]) -> dict[int, DraftCitation]:
    """Source number -> its first citation whose quote really is in that source."""
    valid: dict[int, DraftCitation] = {}
    for cite in draft.citations:
        chunk = sources.get(cite.source)
        if chunk is not None and cite.source not in valid and _quote_in(cite.quote, chunk):
            valid[cite.source] = cite
    return valid


def _short(quote: str) -> str:
    quote = " ".join(quote.split())
    if len(quote) <= MAX_QUOTE:
        return quote
    cut = quote[: MAX_QUOTE - 1].rsplit(" ", 1)[0]
    return cut + "…"


def _finish(
    draft: DraftAnswer, sources: dict[int, Chunk], model: str, language: str
) -> ChatResponse:
    if not draft.grounded:
        return ChatResponse(
            answer=_strip_markers(draft.answer), citations=[], grounded=False, model=model
        )
    valid = _valid_citations(draft, sources)
    renumber: dict[int, int] = {}
    citations: list[Citation] = []

    def number(old: int) -> int | None:
        if old not in valid:
            return None
        if old not in renumber:
            chunk = sources[old]
            citations.append(
                Citation(
                    lecture_id=chunk.lecture_id,
                    slide=chunk.slide,
                    start_sec=chunk.start_sec,
                    end_sec=chunk.end_sec,
                    quote=_short(valid[old].quote),
                )
            )
            renumber[old] = len(citations)
        return renumber[old]

    def replace(match: re.Match) -> str:
        # "[2]" or a combined "[1, 3]" -> "[1][2]" (the contract allows only [n] markers)
        olds = [int(n) for n in re.findall(r"\d+", match.group(2))]
        new = [n for n in dict.fromkeys(number(o) for o in olds) if n is not None]
        return match.group(1) + "".join(f"[{n}]" for n in new) if new else ""

    answer = _outside_code(draft.answer, lambda text: _MARKER.sub(replace, text))
    if not citations:
        # Claimed to come from the lectures, but nothing could be verified (even after the
        # premium retry): never present unverified claims as if they were from the lectures.
        return ChatResponse(answer=_unverified(language), citations=[], grounded=False, model=model)
    return ChatResponse(answer=answer.strip(), citations=citations, grounded=True, model=model)


_MARKER = re.compile(r"(\s?)\[(\d{1,3}(?:\s*,\s*\d{1,3})*)\]")


def _strip_markers(answer: str) -> str:
    return _outside_code(answer, lambda text: _MARKER.sub("", text)).strip()


def _outside_code(text: str, fn) -> str:
    """Apply `fn` to the parts of Markdown `text` outside code spans and fences."""
    parts = re.split(r"(```.*?```|`[^`\n]*`)", text, flags=re.S)
    return "".join(part if i % 2 else fn(part) for i, part in enumerate(parts))


def _unverified(language: str) -> str:
    if language.lower().startswith("ro"):
        return (
            "Nu am găsit în cursurile tale o sursă pentru acest răspuns. "
            "Încearcă să reformulezi întrebarea."
        )
    return "I couldn't find a source in your lectures for this answer. Try rephrasing the question."


def _not_covered(language: str) -> str:
    if language.lower().startswith("ro"):
        return "Cursurile tale nu acoperă încă această întrebare."
    return "Your lectures don't cover this question yet."
