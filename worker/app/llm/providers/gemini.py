"""Google Gemini via the google-genai SDK (free tier for the demo).

Structured output: `response_mime_type="application/json"` + a Pydantic `response_schema`.
Gemini caches repeated prefixes implicitly, so there is no explicit cache breakpoint.
The free tier is rate limited per minute and per day; 429s are retried with backoff.
Overload (5xx) and dropped connections are retried with a longer backoff (issue #57).
Every call has a time limit. On a standard or premium model, a hang or an overload that
survives one retry hands over to the lighter model at once (ModelUnavailable, issue #185).
"""

import functools
import logging
import time

from google import genai
from google.genai import errors, types

from app.config import settings
from app.llm.errors import (
    GenerationError,
    ModelUnavailable,
    QuotaExceeded,
    QuotaExhausted,
    next_pacific_midnight,
    seconds_from_now,
)
from app.llm.providers.base import SYSTEM_PROMPT
from app.llm.types import Image, LLMRequest, LLMResult, Text, Tier, Usage

log = logging.getLogger(__name__)

MAX_ATTEMPTS = 5
# Seconds to wait before retry n (1-based) after a 5xx or a dropped connection. Free-tier
# overload ("503 model overloaded") usually clears within a minute or two.
SERVER_BACKOFF = (5, 15, 30, 60)
# Failed attempts after which a standard/premium model hands over to the lighter one.
HANDOVER_AFTER = 2


def _transport_errors() -> tuple[type[BaseException], ...]:
    """Connection-level errors (drops, resets, timeouts) from whichever HTTP stack the SDK
    uses: httpx or its fork httpx2, whose classes are unrelated to httpx's."""
    found: list[type[BaseException]] = [ConnectionError, TimeoutError]
    for name in ("httpx", "httpx2"):
        try:
            module = __import__(name)
        except ImportError:
            continue
        found.append(module.TransportError)
    return tuple(found)


TRANSPORT_ERRORS = _transport_errors()


def is_closed_client(exc: BaseException) -> bool:
    """httpx refuses to send on a closed client (issue #105). Seen once in a live run
    with parallel jobs; the cause is not confirmed, so the client is rebuilt and the
    request retried instead of failing the lecture."""
    return isinstance(exc, RuntimeError) and "client has been closed" in str(exc)


@functools.cache
def default_client() -> genai.Client:
    if not settings.gemini_api_key:
        raise GenerationError("GEMINI_API_KEY is not set in the worker environment.")
    return genai.Client(api_key=settings.gemini_api_key)


def to_parts(request: LLMRequest) -> list[types.Part]:
    parts = []
    for block in request.content:
        if isinstance(block, Text):
            parts.append(types.Part.from_text(text=block.text))
        elif isinstance(block, Image):
            parts.append(types.Part.from_bytes(data=block.data, mime_type=block.media_type))
    return parts


class GeminiProvider:
    name = "gemini"

    def __init__(self, client: genai.Client | None = None, sleep=time.sleep):
        self._client = client
        self._sleep = sleep

    @property
    def client(self) -> genai.Client:
        return self._client or default_client()

    def run(self, request: LLMRequest, model: str, tier: Tier) -> LLMResult:
        config = types.GenerateContentConfig(
            system_instruction=SYSTEM_PROMPT,
            response_mime_type="application/json",
            response_schema=request.output,
            max_output_tokens=request.max_tokens,
            http_options=types.HttpOptions(timeout=int(settings.gemini_timeout_sec * 1000)),
        )
        response = self._generate(model, to_parts(request), config, _can_hand_over(model, tier))

        finish = _finish_reason(response)
        if finish == "MAX_TOKENS":
            raise GenerationError("The generated output was too long and got cut off.")
        if finish in {"SAFETY", "PROHIBITED_CONTENT", "BLOCKLIST", "RECITATION"}:
            raise GenerationError(f"Gemini declined to process this lecture ({finish}).")

        output = response.parsed
        if not isinstance(output, request.output):
            try:
                output = request.output.model_validate_json(response.text or "")
            except ValueError as exc:
                raise GenerationError(
                    "Gemini returned output that does not match the expected format."
                ) from exc

        meta = response.usage_metadata
        usage = Usage(
            input_tokens=(meta.prompt_token_count or 0) if meta else 0,
            output_tokens=(meta.candidates_token_count or 0) if meta else 0,
            cache_read_tokens=(meta.cached_content_token_count or 0) if meta else 0,
        )
        return LLMResult(
            output=output,
            model=getattr(response, "model_version", None) or model,
            provider=self.name,
            tier=tier,
            usage=usage,
            cost_usd=0.0,  # free tier
        )

    def _generate(self, model: str, parts: list, config, hand_over: bool = False):
        for attempt in range(1, MAX_ATTEMPTS + 1):
            last = attempt == MAX_ATTEMPTS
            try:
                return self.client.models.generate_content(
                    model=model, contents=parts, config=config
                )
            except errors.ClientError as exc:
                if exc.code == 429 and is_daily_quota(exc):
                    raise QuotaExhausted(
                        f"Gemini free-tier daily quota for {model} is used up; try tomorrow "
                        "or use another model.",
                        retry_at=next_pacific_midnight(),
                    ) from exc
                if exc.code == 429 and not last:
                    wait = 15 * attempt  # free tier: per-minute quotas
                    log.warning("Gemini rate limited, retrying in %ds", wait)
                    self._sleep(wait)
                    continue
                if exc.code in (401, 403):
                    raise GenerationError("Gemini API key is missing or invalid.") from exc
                if exc.code == 429:
                    raise QuotaExceeded(
                        "Gemini free-tier quota reached; try again in a minute.",
                        retry_at=seconds_from_now(retry_delay(exc) or 60),
                    ) from exc
                raise GenerationError(f"Gemini rejected the request ({exc.code}).") from exc
            except errors.ServerError as exc:
                if hand_over and attempt >= HANDOVER_AFTER:
                    raise ModelUnavailable(f"Gemini {model} is overloaded ({exc.code}).") from exc
                if not last:
                    self._retry_later(attempt, f"server error {exc.code}")
                    continue
                raise GenerationError(
                    f"Gemini is overloaded or unavailable ({exc.code}); try again in a few minutes."
                ) from exc
            except errors.APIError as exc:
                raise GenerationError(f"Gemini API error: {exc}") from exc
            except TRANSPORT_ERRORS as exc:
                if hand_over and (_is_timeout(exc) or attempt >= HANDOVER_AFTER):
                    raise ModelUnavailable(
                        f"Gemini {model} did not answer ({type(exc).__name__})."
                    ) from exc
                if not last:
                    self._retry_later(attempt, type(exc).__name__)
                    continue
                raise GenerationError(
                    "Could not reach Gemini (the connection kept dropping); try again."
                ) from exc
            except RuntimeError as exc:
                if not is_closed_client(exc):
                    raise
                if self._client is None:
                    default_client.cache_clear()  # the next access builds a fresh client
                if not last:
                    log.warning("Gemini client was closed; retrying with a new client")
                    continue
                raise GenerationError("The Gemini connection was closed; try again.") from exc
        raise GenerationError("Gemini request failed.")  # pragma: no cover

    def _retry_later(self, attempt: int, reason: str) -> None:
        wait = SERVER_BACKOFF[min(attempt, len(SERVER_BACKOFF)) - 1]
        log.warning("Gemini %s, retrying in %ds", reason, wait)
        self._sleep(wait)


def _can_hand_over(model: str, tier: Tier) -> bool:
    """A lighter, different Gemini model exists to take over (#185)."""
    return tier > Tier.FAST and not settings.force_tier and settings.gemini_fast_model != model


def _is_timeout(exc: BaseException) -> bool:
    return isinstance(exc, TimeoutError) or "Timeout" in type(exc).__name__


def _finish_reason(response) -> str | None:
    candidates = getattr(response, "candidates", None) or []
    if not candidates or candidates[0].finish_reason is None:
        return None
    reason = candidates[0].finish_reason
    return getattr(reason, "name", None) or str(reason)


def retry_delay(exc: errors.APIError) -> float | None:
    """Seconds Gemini suggests waiting (google.rpc.RetryInfo `retryDelay`, e.g. "37s")."""
    details = exc.details if isinstance(exc.details, dict) else {}
    for item in details.get("error", {}).get("details", []) or []:
        delay = str((item or {}).get("retryDelay", "")).strip()
        if delay.endswith("s"):
            try:
                return float(delay[:-1])
            except ValueError:
                return None
    return None


def is_daily_quota(exc: errors.APIError) -> bool:
    """True when a 429 is for a per-day quota (resets in hours), not a per-minute one."""
    details = exc.details if isinstance(exc.details, dict) else {}
    for item in details.get("error", {}).get("details", []) or []:
        for violation in (item or {}).get("violations", []) or []:
            if "PerDay" in str((violation or {}).get("quotaId", "")):
                return True
    return False
