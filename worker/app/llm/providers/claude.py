"""Claude via the Anthropic SDK: structured outputs, prompt caching, refusal fallback, batches."""

import functools
import logging

import anthropic
from anthropic.types.messages.batch_create_params import Request

from app.config import settings
from app.llm.errors import GenerationError, QuotaExceeded, seconds_from_now
from app.llm.pricing import estimate_cost
from app.llm.providers.base import SYSTEM_PROMPT
from app.llm.types import Image, LLMRequest, LLMResult, Text, Tier, Usage

log = logging.getLogger(__name__)

FALLBACK_BETA = "server-side-fallback-2026-07-01"
# Haiku 5.5 has no server-side refusal fallback; the other current models accept "default".
NO_FALLBACK_MODELS = {"claude-haiku-5-5"}


@functools.cache
def default_client() -> anthropic.Anthropic:
    # Explicit timeout: long notes can take several minutes to generate.
    kwargs = {"timeout": 900.0, "max_retries": 3}
    if settings.anthropic_api_key:
        kwargs["api_key"] = settings.anthropic_api_key
    return anthropic.Anthropic(**kwargs)


def to_content(request: LLMRequest, cache_ttl: str | None = None) -> list[dict]:
    blocks: list[dict] = []
    for block in request.content:
        if isinstance(block, Text):
            blocks.append({"type": "text", "text": block.text})
        elif isinstance(block, Image):
            blocks.append(
                {
                    "type": "image",
                    "source": {
                        "type": "base64",
                        "media_type": block.media_type,
                        "data": _b64(block.data),
                    },
                }
            )
    if request.cache_prefix:
        marker = {"type": "ephemeral", **({"ttl": cache_ttl} if cache_ttl else {})}
        index = request.cache_prefix - 1
        blocks[index] = {**blocks[index], "cache_control": marker}
    return blocks


def _b64(data: bytes) -> str:
    import base64

    return base64.standard_b64encode(data).decode("ascii")


def _usage(raw) -> Usage:
    return Usage(
        input_tokens=raw.input_tokens or 0,
        output_tokens=raw.output_tokens or 0,
        cache_read_tokens=getattr(raw, "cache_read_input_tokens", 0) or 0,
        cache_write_tokens=getattr(raw, "cache_creation_input_tokens", 0) or 0,
    )


class ClaudeProvider:
    name = "claude"

    def __init__(self, client: anthropic.Anthropic | None = None):
        self._client = client

    @property
    def client(self) -> anthropic.Anthropic:
        return self._client or default_client()

    # --- realtime ------------------------------------------------------------------------

    def run(self, request: LLMRequest, model: str, tier: Tier) -> LLMResult:
        kwargs = {}
        if model not in NO_FALLBACK_MODELS:
            kwargs = {"betas": [FALLBACK_BETA], "fallbacks": "default"}
        try:
            response = self.client.beta.messages.parse(
                model=model,
                max_tokens=request.max_tokens,
                system=SYSTEM_PROMPT,
                messages=[{"role": "user", "content": to_content(request)}],
                output_format=request.output,
                output_config={"effort": request.effort},
                **kwargs,
            )
        except anthropic.AuthenticationError as exc:
            raise GenerationError("Anthropic credentials are missing or invalid.") from exc
        except anthropic.BadRequestError as exc:
            raise GenerationError(f"Claude rejected the request: {exc.message}") from exc
        except anthropic.RateLimitError as exc:
            raise QuotaExceeded(
                "Claude is rate limited; try again later.",
                retry_at=seconds_from_now(_retry_after(exc) or 60),
            ) from exc
        except anthropic.APIStatusError as exc:
            raise GenerationError(f"Claude API error {exc.status_code}: {exc.message}") from exc
        except anthropic.APIConnectionError as exc:
            raise GenerationError("Could not reach the Claude API.") from exc

        _check_stop(response.stop_reason, response.stop_details)
        if response.parsed_output is None:
            raise GenerationError("Claude returned output that does not match the expected format.")
        usage = _usage(response.usage)
        return LLMResult(
            output=response.parsed_output,
            model=response.model,
            provider=self.name,
            tier=tier,
            usage=usage,
            cost_usd=estimate_cost(response.model, usage),
        )

    # --- batch (50% off, no fallbacks, 1-hour cache TTL) ---------------------------------

    def submit_batch(self, items: dict[str, tuple[LLMRequest, str, Tier]]) -> str:
        requests = [
            Request(
                custom_id=custom_id,
                params={
                    "model": model,
                    "max_tokens": request.max_tokens,
                    "system": SYSTEM_PROMPT,
                    "messages": [{"role": "user", "content": to_content(request, cache_ttl="1h")}],
                    "output_config": {
                        "effort": request.effort,
                        "format": {
                            "type": "json_schema",
                            "schema": anthropic.transform_schema(request.output),
                        },
                    },
                },
            )
            for custom_id, (request, model, _tier) in items.items()
        ]
        try:
            batch = self.client.messages.batches.create(requests=requests)
        except anthropic.APIError as exc:
            raise GenerationError(f"Could not submit the batch: {exc}") from exc
        log.info("Submitted batch %s with %d requests", batch.id, len(requests))
        return batch.id

    def batch_done(self, batch_id: str) -> bool:
        return self.client.messages.batches.retrieve(batch_id).processing_status == "ended"

    def collect_batch(
        self, batch_id: str, items: dict[str, tuple[LLMRequest, str, Tier]]
    ) -> dict[str, LLMResult | Exception]:
        results: dict[str, LLMResult | Exception] = {}
        for entry in self.client.messages.batches.results(batch_id):
            item = items.get(entry.custom_id)
            if item is None:
                continue
            request, _model, tier = item
            outcome = entry.result
            if outcome.type != "succeeded":
                results[entry.custom_id] = GenerationError(f"Batch request {outcome.type}.")
                continue
            message = outcome.message
            try:
                _check_stop(message.stop_reason, getattr(message, "stop_details", None))
                text = next(b.text for b in message.content if b.type == "text")
                output = request.output.model_validate_json(text)
            except (GenerationError, StopIteration, ValueError) as exc:
                results[entry.custom_id] = (
                    exc
                    if isinstance(exc, GenerationError)
                    else GenerationError("Batch output does not match the expected format.")
                )
                continue
            usage = _usage(message.usage)
            results[entry.custom_id] = LLMResult(
                output=output,
                model=message.model,
                provider=self.name,
                tier=tier,
                usage=usage,
                cost_usd=estimate_cost(message.model, usage, batch=True, cache_ttl="1h"),
                batch=True,
            )
        for custom_id in items.keys() - results.keys():
            results[custom_id] = GenerationError("Batch returned no result for this request.")
        return results


def _check_stop(stop_reason: str | None, stop_details) -> None:
    if stop_reason == "refusal":
        category = getattr(stop_details, "category", None) if stop_details else None
        raise GenerationError(f"Claude declined to process this lecture (category: {category}).")
    if stop_reason == "max_tokens":
        raise GenerationError("The generated output was too long and got cut off.")


def _retry_after(exc: anthropic.APIStatusError) -> float | None:
    """Seconds from the `retry-after` header of a rate-limit response, if any."""
    try:
        return float(exc.response.headers.get("retry-after", ""))
    except (AttributeError, TypeError, ValueError):
        return None
