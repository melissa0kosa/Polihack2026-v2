"""Provider-neutral request/response types for the LLM layer."""

from dataclasses import dataclass, field
from enum import IntEnum, StrEnum

from pydantic import BaseModel


class Tier(IntEnum):
    """Ordered: escalation goes to the next higher tier."""

    FAST = 1  # routine checks and formatting
    STANDARD = 2  # study aids: notes, cards, comparisons
    PREMIUM = 3  # hard or high-value cases only

    @classmethod
    def parse(cls, value: str) -> "Tier":
        return cls[value.strip().upper()]


class Task(StrEnum):
    NOTES = "notes"
    CARDS = "cards"
    VERIFY_NOTES = "verify_notes"
    REVIEW_QUESTIONS = "review_questions"
    CHAT_REWRITE = "chat_rewrite"
    CHAT_RERANK = "chat_rerank"
    CHAT_ANSWER = "chat_answer"
    CONCEPT_LINKS = "concept_links"
    PLAN_ADVICE = "plan_advice"


@dataclass(frozen=True)
class Text:
    text: str


@dataclass(frozen=True)
class Image:
    data: bytes
    media_type: str = "image/png"


Block = Text | Image


@dataclass(frozen=True)
class LLMRequest:
    task: Task
    content: list[Block]
    output: type[BaseModel]
    effort: str = "medium"  # low | medium | high (providers map or ignore it)
    max_tokens: int = 32000
    # The first `cache_prefix` blocks are the lecture source, identical across a lecture's
    # calls: providers with explicit prompt caching put the cache breakpoint there.
    cache_prefix: int = 0


@dataclass
class Usage:
    input_tokens: int = 0
    output_tokens: int = 0
    cache_read_tokens: int = 0
    cache_write_tokens: int = 0


@dataclass
class LLMResult:
    output: BaseModel
    model: str  # the model that actually served the request
    provider: str
    tier: Tier
    usage: Usage = field(default_factory=Usage)
    cost_usd: float = 0.0
    from_cache: bool = False  # deduplicated: served from the response cache, no API call
    batch: bool = False
