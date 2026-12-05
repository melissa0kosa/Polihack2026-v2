from typing import Protocol

from app.llm.types import LLMRequest, LLMResult, Tier

SYSTEM_PROMPT = (
    "You are a study assistant for university students. You turn lecture material into "
    "accurate study material. Use only information from the provided lecture source; never "
    "add facts that are not in it. Every claim you write must cite where it comes from in the "
    "source."
)


class Provider(Protocol):
    name: str

    def run(self, request: LLMRequest, model: str, tier: Tier) -> LLMResult:
        """One structured-output call. Raises GenerationError on failure."""
        ...


class BatchProvider(Provider, Protocol):
    def submit_batch(self, items: dict[str, tuple[LLMRequest, str, Tier]]) -> str:
        """Submit {custom_id: (request, model, tier)}; returns a batch id."""
        ...

    def batch_done(self, batch_id: str) -> bool: ...

    def collect_batch(
        self, batch_id: str, items: dict[str, tuple[LLMRequest, str, Tier]]
    ) -> dict[str, LLMResult | Exception]: ...
