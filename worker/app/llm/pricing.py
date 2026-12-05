"""Estimated USD cost per call, and a ledger of all calls for cost reporting.

Prices are USD per million tokens, Anthropic list prices as cached on 2026-11-03; check
https://platform.claude.com/docs/en/about-claude/pricing before quoting them. Free-tier
providers cost 0.
"""

import logging
import threading
from collections import deque
from dataclasses import dataclass

from app.llm.types import LLMResult, Task, Tier, Usage

log = logging.getLogger(__name__)


@dataclass(frozen=True)
class Price:
    input: float
    output: float
    cache_read: float


PRICES: dict[str, Price] = {
    "claude-opus-5-5": Price(input=4.00, output=20.00, cache_read=0.20),
    "claude-sonnet-5-5": Price(input=2.00, output=10.00, cache_read=0.10),
    # Haiku 5.5 list price for prompts up to 100K tokens ($0.50 / $2.50 above).
    "claude-haiku-5-5": Price(input=0.10, output=0.50, cache_read=0.01),
}
CACHE_WRITE_MULTIPLIER = {"5m": 1.25, "1h": 2.0}
BATCH_DISCOUNT = 0.5


def estimate_cost(model: str, usage: Usage, *, batch: bool = False, cache_ttl: str = "5m") -> float:
    price = PRICES.get(model)
    if price is None:  # free tier or unknown model
        return 0.0
    cost = (
        usage.input_tokens * price.input
        + usage.output_tokens * price.output
        + usage.cache_read_tokens * price.cache_read
        + usage.cache_write_tokens * price.input * CACHE_WRITE_MULTIPLIER[cache_ttl]
    ) / 1_000_000
    return cost * BATCH_DISCOUNT if batch else cost


@dataclass(frozen=True)
class LedgerEntry:
    task: Task
    tier: Tier
    provider: str
    model: str
    usage: Usage
    cost_usd: float
    from_cache: bool
    batch: bool


class Ledger:
    """In-process record of the most recent LLM calls (thread-safe, bounded)."""

    def __init__(self, max_entries: int = 10_000) -> None:
        self._lock = threading.Lock()
        self.entries: deque[LedgerEntry] = deque(maxlen=max_entries)

    def record(self, task: Task, result: LLMResult) -> None:
        entry = LedgerEntry(
            task=task,
            tier=result.tier,
            provider=result.provider,
            model=result.model,
            usage=result.usage,
            cost_usd=result.cost_usd,
            from_cache=result.from_cache,
            batch=result.batch,
        )
        with self._lock:
            self.entries.append(entry)
        log.info(
            "%s via %s/%s (%s)%s: %d in, %d out, %d cache read -> $%.4f",
            task,
            result.provider,
            result.model,
            result.tier.name.lower(),
            " [dedup hit]" if result.from_cache else " [batch]" if result.batch else "",
            result.usage.input_tokens,
            result.usage.output_tokens,
            result.usage.cache_read_tokens,
            result.cost_usd,
        )

    def summary(self) -> dict:
        with self._lock:
            entries = list(self.entries)
        return {
            "calls": len(entries),
            "dedup_hits": sum(e.from_cache for e in entries),
            "batched": sum(e.batch for e in entries),
            "cost_usd": round(sum(e.cost_usd for e in entries), 6),
            "by_tier": {
                t.name.lower(): sum(e.tier == t and not e.from_cache for e in entries) for t in Tier
            },
        }


ledger = Ledger()
