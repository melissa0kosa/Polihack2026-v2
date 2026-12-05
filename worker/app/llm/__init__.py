"""LLM layer: tiered routing, quality-gated escalation, response cache, batch, cost ledger.

    result = generate(request, extraction=..., gate=...)

1. Pick the starting tier for the task (hard lectures start at premium).
2. Serve from the response cache if the identical request was generated before.
3. Otherwise call the provider; record usage and estimated cost in the ledger.
4. If the call fails or `gate(output)` rejects it, retry once on the premium tier.
"""

import functools
import logging
import time
from collections.abc import Callable
from pathlib import Path

from app.config import settings
from app.extract import ExtractionResult
from app.llm.cache import NullCache, ResponseCache, request_key
from app.llm.errors import GenerationError, ModelUnavailable, QuotaExceeded, QuotaExhausted
from app.llm.pricing import ledger
from app.llm.providers.base import Provider
from app.llm.router import Route, lighter_tier, next_tier, route, starting_tier
from app.llm.types import Block, Image, LLMRequest, LLMResult, Task, Text, Tier, Usage

__all__ = [
    "Block",
    "GenerationError",
    "QuotaExceeded",
    "QuotaExhausted",
    "Image",
    "LLMRequest",
    "LLMResult",
    "Task",
    "Text",
    "Tier",
    "generate",
    "run_batch",
    "set_providers",
]

log = logging.getLogger(__name__)

# Returns None if the output is good enough, else a reason to escalate.
Gate = Callable[[object], str | None]

_providers: dict[str, Provider] = {}


def set_providers(providers: dict[str, Provider] | None) -> None:
    """Override providers (tests); None restores the real ones."""
    _providers.clear()
    if providers:
        _providers.update(providers)


def provider(name: str) -> Provider:
    if name not in _providers:
        if name == "claude":
            from app.llm.providers.claude import ClaudeProvider

            _providers[name] = ClaudeProvider()
        elif name == "gemini":
            from app.llm.providers.gemini import GeminiProvider

            _providers[name] = GeminiProvider()
        else:
            raise GenerationError(f"Unknown LLM provider: {name}")
    return _providers[name]


@functools.cache
def _file_cache(root: str) -> ResponseCache:
    return ResponseCache(Path(root))


def response_cache():
    return _file_cache(settings.llm_cache_dir) if settings.llm_cache else NullCache()


def run(request: LLMRequest, route_: Route) -> LLMResult:
    """One call on a fixed route, with response-cache dedup and ledger recording."""
    cache = response_cache()
    key = request_key(request, route_.provider, route_.model)
    hit = cache.get(key)
    if hit is not None:
        try:
            result = LLMResult(
                output=request.output.model_validate(hit["output"]),
                model=hit["model"],
                provider=route_.provider,
                tier=route_.tier,
                usage=Usage(),
                cost_usd=0.0,
                from_cache=True,
            )
        except (KeyError, ValueError):
            log.warning("Ignoring stale cache entry for %s", request.task)
        else:
            ledger.record(request.task, result)
            return result

    result = provider(route_.provider).run(request, route_.model, route_.tier)
    cache.put(key, {"model": result.model, "output": result.output.model_dump(mode="json")})
    ledger.record(request.task, result)
    return result


def generate(
    request: LLMRequest,
    *,
    extraction: ExtractionResult | None = None,
    gate: Gate | None = None,
    premium: bool = False,
) -> LLMResult:
    """Route, run, and escalate once to premium on failure or a failed quality gate."""
    current = route(starting_tier(request.task, extraction, premium))
    try:
        result = _run_or_lighter(request, current)
        reason = gate(result.output) if gate else None
    except GenerationError as exc:
        result, reason = None, exc.message

    if reason is None:
        return result
    upper = next_tier(current)
    if upper is None:
        if result is None:
            raise GenerationError(reason)
        log.warning("%s below quality bar (%s); no higher tier available", request.task, reason)
        return result

    log.info("Escalating %s from %s to %s: %s", request.task, current.model, upper.model, reason)
    try:
        return _run_or_lighter(request, upper, tried={current.model})
    except GenerationError:
        if result is not None:
            return result  # keep the standard-tier output rather than failing
        raise


def _run_or_lighter(request: LLMRequest, route_: Route, tried: set[str] | None = None) -> LLMResult:
    """Run on `route_`; if its model's daily quota is used up, or it hangs or stays
    overloaded (#185), run on the fast model (unless that one was already `tried`)."""
    try:
        return run(request, route_)
    except (QuotaExhausted, ModelUnavailable) as exc:
        lower = lighter_tier(route_)
        if lower is None or lower.model in (tried or set()):
            raise
        log.warning("%s: %s Using %s instead.", request.task, exc.message, lower.model)
        return run(request, lower)


def run_batch(
    requests: dict[str, LLMRequest],
    *,
    extraction_for: Callable[[str], ExtractionResult | None] = lambda _id: None,
    poll_seconds: float = 30.0,
    timeout_seconds: float = 24 * 3600,
    sleep=time.sleep,
) -> dict[str, LLMResult | GenerationError]:
    """Process many independent requests for work nobody is waiting on.

    Cache hits are served immediately. With a batch-capable provider (Claude) the rest go
    through the Message Batches API at 50% off; items that fail are retried in realtime with
    escalation. Other providers run the requests one by one.
    """
    results: dict[str, LLMResult | GenerationError] = {}
    pending: dict[str, tuple[LLMRequest, str, Tier]] = {}
    by_provider: dict[str, dict[str, tuple[LLMRequest, str, Tier]]] = {}

    for custom_id, request in requests.items():
        route_ = route(starting_tier(request.task, extraction_for(custom_id)))
        hit = response_cache().get(request_key(request, route_.provider, route_.model))
        if hit is not None:
            results[custom_id] = run(request, route_)  # records the dedup hit
            continue
        pending[custom_id] = (request, route_.model, route_.tier)
        by_provider.setdefault(route_.provider, {})[custom_id] = pending[custom_id]

    for name, items in by_provider.items():
        prov = provider(name)
        if not hasattr(prov, "submit_batch"):
            for custom_id, (request, _model, _tier) in items.items():
                results[custom_id] = _safe(
                    lambda r=request, c=custom_id: generate(r, extraction=extraction_for(c))
                )
            continue

        batch_id = prov.submit_batch(items)
        waited = 0.0
        while not prov.batch_done(batch_id):
            if waited >= timeout_seconds:
                raise GenerationError(f"Batch {batch_id} did not finish in time.")
            sleep(poll_seconds)
            waited += poll_seconds

        for custom_id, outcome in prov.collect_batch(batch_id, items).items():
            request, model, tier = items[custom_id]
            if isinstance(outcome, LLMResult):
                key = request_key(request, name, model)
                output = outcome.output.model_dump(mode="json")
                response_cache().put(key, {"model": outcome.model, "output": output})
                ledger.record(request.task, outcome)
                results[custom_id] = outcome
            else:
                log.warning("Batch item %s failed (%s); retrying in realtime", custom_id, outcome)
                results[custom_id] = _safe(
                    lambda r=request, c=custom_id: generate(r, extraction=extraction_for(c))
                )
    return results


def _safe(fn: Callable[[], LLMResult]) -> LLMResult | GenerationError:
    try:
        return fn()
    except GenerationError as exc:
        return exc
