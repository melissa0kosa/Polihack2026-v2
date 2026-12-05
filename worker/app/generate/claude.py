"""Thin wrapper around the Anthropic SDK for structured-output calls."""

import functools
import logging

import anthropic
from pydantic import BaseModel

from app.config import settings

log = logging.getLogger(__name__)

SYSTEM_PROMPT = (
    "You are a study assistant for university students. You turn lecture material into "
    "accurate study material. Use only information from the provided lecture source; never "
    "add facts that are not in it. Every claim you write must cite where it comes from in the "
    "source."
)

# Server-side refusal fallback: if the model declines, the API re-runs the request on a
# fallback model chosen by refusal category, inside the same call.
FALLBACK_BETA = "server-side-fallback-2026-07-01"


class GenerationError(Exception):
    """Maps to the contract error code `generation_failed` (docs/contracts.md 3.6)."""

    code = "generation_failed"

    def __init__(self, message: str):
        super().__init__(message)
        self.message = message


@functools.cache
def default_client() -> anthropic.Anthropic:
    # Explicit timeout: generation of long notes can take several minutes.
    kwargs = {"timeout": 900.0, "max_retries": 3}
    if settings.anthropic_api_key:
        kwargs["api_key"] = settings.anthropic_api_key
    return anthropic.Anthropic(**kwargs)


def parse[T: BaseModel](
    client: anthropic.Anthropic,
    *,
    model: str,
    effort: str,
    content: list[dict],
    output: type[T],
    max_tokens: int = 32000,
) -> tuple[T, str]:
    """One structured-output request. Returns the parsed object and the model that served it."""
    try:
        response = client.beta.messages.parse(
            model=model,
            max_tokens=max_tokens,
            system=SYSTEM_PROMPT,
            messages=[{"role": "user", "content": content}],
            output_format=output,
            output_config={"effort": effort},
            betas=[FALLBACK_BETA],
            fallbacks="default",
        )
    except anthropic.AuthenticationError as exc:
        raise GenerationError("Anthropic API key is missing or invalid.") from exc
    except anthropic.BadRequestError as exc:
        raise GenerationError(f"Claude rejected the request: {exc.message}") from exc
    except anthropic.RateLimitError as exc:
        raise GenerationError("Claude is rate limited; try again later.") from exc
    except anthropic.APIStatusError as exc:
        raise GenerationError(f"Claude API error {exc.status_code}: {exc.message}") from exc
    except anthropic.APIConnectionError as exc:
        raise GenerationError("Could not reach the Claude API.") from exc

    if response.stop_reason == "refusal":
        category = response.stop_details.category if response.stop_details else None
        raise GenerationError(f"Claude declined to process this lecture (category: {category}).")
    if response.stop_reason == "max_tokens":
        raise GenerationError("The generated output was too long and got cut off.")
    if response.parsed_output is None:
        raise GenerationError("Claude returned output that does not match the expected format.")

    log.info(
        "Claude %s: %s in / %s out tokens (cache read %s), request %s",
        response.model,
        response.usage.input_tokens,
        response.usage.output_tokens,
        response.usage.cache_read_input_tokens,
        response._request_id,
    )
    return response.parsed_output, response.model
