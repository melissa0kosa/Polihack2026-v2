"""Which provider/model handles a task, and when to escalate to the premium tier."""

import re
from dataclasses import dataclass

from app.config import settings
from app.extract import ExtractionResult, SourceKind
from app.llm.types import Task, Tier

# Default tier per task: routine checks are fast, study aids are standard.
TASK_TIER = {
    Task.VERIFY_NOTES: Tier.FAST,
    Task.REVIEW_QUESTIONS: Tier.FAST,
    Task.NOTES: Tier.STANDARD,
    Task.CARDS: Tier.STANDARD,
    # Chat (#72): rewriting and reranking are mechanical; the answer needs a mid model and
    # escalates through its quality gate (no verifiable citation), not up front.
    Task.CHAT_REWRITE: Tier.FAST,
    Task.CHAT_RERANK: Tier.FAST,
    Task.CHAT_ANSWER: Tier.STANDARD,
    # Knowledge graph (#173): naming links between known concepts is mechanical.
    Task.CONCEPT_LINKS: Tier.FAST,
    # Study-plan advice (#174): a short summary in, weights and one or two sentences out.
    Task.PLAN_ADVICE: Tier.FAST,
}
# Tasks that move to premium for hard lectures. Checks stay fast: they are simple yes/no.
ESCALATABLE = {Task.NOTES, Task.CARDS}

LOW_TEXT_CHARS = 80
IMAGE_HEAVY_RATIO = 0.4  # share of slides that are mostly images (diagrams, scans)
MATH_DENSITY = 0.02  # math symbols per character
LONG_SOURCE_CHARS = 200_000  # ~50k tokens
_MATH = re.compile(r"[=∑∫√≤≥≠≈→←⇒∀∃∈∉⊂⊆∩∪∞∂∇πλμσθαβγδΔΩ^_{}\\]")


@dataclass(frozen=True)
class Route:
    provider: str
    model: str
    tier: Tier


def profile_models() -> dict[Tier, tuple[str, str]]:
    """LLM_PROFILE=free -> Gemini free tier for everything; claude -> Haiku/Sonnet/Opus."""
    if settings.llm_profile == "claude":
        return {
            Tier.FAST: ("claude", settings.claude_fast_model),
            Tier.STANDARD: ("claude", settings.claude_standard_model),
            Tier.PREMIUM: ("claude", settings.claude_premium_model),
        }
    return {
        Tier.FAST: ("gemini", settings.gemini_fast_model),
        Tier.STANDARD: ("gemini", settings.gemini_standard_model),
        Tier.PREMIUM: ("gemini", settings.gemini_premium_model),
    }


def route(tier: Tier) -> Route:
    if settings.force_tier:
        tier = Tier.parse(settings.force_tier)
    provider, model = profile_models()[tier]
    return Route(provider=provider, model=model, tier=tier)


def starting_tier(task: Task, extraction: ExtractionResult | None, premium: bool = False) -> Tier:
    tier = TASK_TIER[task]
    if task in ESCALATABLE and (premium or (extraction is not None and is_hard(extraction))):
        return Tier.PREMIUM
    return tier


def next_tier(route_: Route) -> Route | None:
    """The premium route if it is actually a different model; None if already at the top."""
    if route_.tier >= Tier.PREMIUM or settings.force_tier:
        return None
    upper = route(Tier.PREMIUM)
    return upper if upper.model != route_.model or upper.provider != route_.provider else None


def lighter_tier(route_: Route) -> Route | None:
    """The fast route, used when this route's model has no daily quota left; None if it
    is already the fast model."""
    if route_.tier <= Tier.FAST or settings.force_tier:
        return None
    lower = route(Tier.FAST)
    return lower if lower.model != route_.model or lower.provider != route_.provider else None


def is_hard(extraction: ExtractionResult) -> bool:
    """Lectures that a mid-tier model tends to get wrong: mostly images, math, very long."""
    if extraction.kind == SourceKind.SLIDES:
        slides = extraction.slides
        texts = [s.text + "\n" + s.speaker_notes for s in slides]
        low_text = sum(len(s.text.strip()) < LOW_TEXT_CHARS for s in slides)
        if slides and low_text / len(slides) > IMAGE_HEAVY_RATIO:
            return True
    else:
        texts = [s.text for s in extraction.segments]
    joined = "\n".join(texts)
    if len(joined) > LONG_SOURCE_CHARS:
        return True
    return bool(joined) and len(_MATH.findall(joined)) / len(joined) > MATH_DENSITY
