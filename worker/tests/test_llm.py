"""Router, escalation, response-cache dedup, batch, cost ledger and the Gemini provider."""

from types import SimpleNamespace

import httpx
import pytest

try:
    import httpx2
except ImportError:  # optional: only present with newer google-genai
    httpx2 = None
from google.genai import errors as genai_errors
from pydantic import BaseModel

from app import llm
from app.config import settings
from app.extract import ExtractedSlide, ExtractionResult, SourceKind, TranscriptSegment
from app.generate.source import dedupe_slides, source_blocks
from app.llm import GenerationError, LLMRequest, Task, Text, Tier
from app.llm.cache import ResponseCache, request_key
from app.llm.pricing import Usage, estimate_cost, ledger
from app.llm.providers import gemini as gemini_module
from app.llm.providers.claude import FALLBACK_BETA, ClaudeProvider
from app.llm.providers.gemini import GeminiProvider
from app.llm.router import is_hard, route, starting_tier
from tests.fakes import FakeClaude, reply, use


class Answer(BaseModel):
    value: str


def request(task=Task.NOTES, text="source text", prompt="do it") -> LLMRequest:
    return LLMRequest(task=task, content=[Text(text), Text(prompt)], output=Answer, cache_prefix=1)


@pytest.fixture
def tiers(monkeypatch):
    """Realistic Claude tiers: Haiku / Sonnet / Opus."""
    monkeypatch.setattr(settings, "claude_fast_model", "claude-haiku-5-5")
    monkeypatch.setattr(settings, "claude_standard_model", "claude-sonnet-5-5")
    monkeypatch.setattr(settings, "claude_premium_model", "claude-opus-5-5")


@pytest.fixture
def cache(monkeypatch, tmp_path):
    monkeypatch.setattr(settings, "llm_cache", True)
    monkeypatch.setattr(settings, "llm_cache_dir", str(tmp_path / "cache"))


def slides(*texts: str) -> ExtractionResult:
    return ExtractionResult(
        kind=SourceKind.SLIDES,
        slides=[ExtractedSlide(slide=i, text=t) for i, t in enumerate(texts, start=1)],
    )


PLAIN = "A heap is a complete binary tree where every parent is smaller than its children."


# --- routing -------------------------------------------------------------------------------


def test_tasks_start_on_their_tier(tiers):
    easy = slides(PLAIN, PLAIN + " Insert is O(log n).")
    assert route(starting_tier(Task.VERIFY_NOTES, easy)).model == "claude-haiku-5-5"
    assert route(starting_tier(Task.REVIEW_QUESTIONS, easy)).model == "claude-haiku-5-5"
    assert route(starting_tier(Task.NOTES, easy)).model == "claude-sonnet-5-5"
    assert route(starting_tier(Task.CARDS, easy)).model == "claude-sonnet-5-5"


def test_hard_lectures_and_premium_flag_start_on_premium(tiers):
    image_heavy = slides("", "", PLAIN)  # 2 of 3 slides are images/scans
    assert is_hard(image_heavy)
    assert starting_tier(Task.NOTES, image_heavy) == Tier.PREMIUM
    assert starting_tier(Task.VERIFY_NOTES, image_heavy) == Tier.FAST  # checks stay cheap
    assert starting_tier(Task.CARDS, slides(PLAIN), premium=True) == Tier.PREMIUM


def test_math_heavy_and_long_sources_are_hard():
    assert is_hard(slides("∑ x_i^2 = ∫ f(x) dx, λ ≤ μ, ∀ε>0 ∃δ: |x-y|<δ ⇒ |f(x)-f(y)|<ε"))
    long = ExtractionResult(
        kind=SourceKind.RECORDING,
        segments=[
            TranscriptSegment(start_sec=i, end_sec=i + 1, text="word " * 50) for i in range(1000)
        ],
        duration_sec=1000,
    )
    assert is_hard(long)
    assert not is_hard(slides(PLAIN, PLAIN))


def test_force_tier_overrides_routing(tiers, monkeypatch):
    monkeypatch.setattr(settings, "force_tier", "premium")
    assert route(Tier.FAST).model == "claude-opus-5-5"


def test_free_profile_routes_to_gemini(monkeypatch):
    monkeypatch.setattr(settings, "llm_profile", "free")
    r = route(Tier.STANDARD)
    assert (r.provider, r.model) == ("gemini", settings.gemini_standard_model)


# --- escalation ----------------------------------------------------------------------------


def test_failed_quality_gate_escalates_once_to_premium(tiers):
    claude = FakeClaude(
        reply(Answer(value="weak"), model="claude-sonnet-5-5"), reply(Answer(value="good"))
    )
    use(claude)

    result = llm.generate(request(), gate=lambda out: None if out.value == "good" else "weak")

    assert result.output.value == "good" and result.tier == Tier.PREMIUM
    assert [c["model"] for c in claude.calls] == ["claude-sonnet-5-5", "claude-opus-5-5"]


def test_generation_error_escalates_and_premium_failure_keeps_nothing(tiers):
    claude = FakeClaude(reply(None, stop_reason="max_tokens"), reply(Answer(value="ok")))
    use(claude)
    assert llm.generate(request()).output.value == "ok"

    use(FakeClaude(reply(None, stop_reason="refusal"), reply(None, stop_reason="refusal")))
    with pytest.raises(GenerationError):
        llm.generate(request())


def test_premium_failure_after_weak_output_keeps_the_standard_result(tiers):
    use(FakeClaude(reply(Answer(value="weak")), reply(None, stop_reason="refusal")))
    result = llm.generate(request(), gate=lambda out: "weak")
    assert result.output.value == "weak" and result.tier == Tier.STANDARD


def test_no_escalation_when_premium_is_the_same_model():
    # conftest puts Opus on every tier: a failed gate returns the output, one call only
    claude = FakeClaude(reply(Answer(value="weak")))
    use(claude)
    assert llm.generate(request(), gate=lambda out: "weak").output.value == "weak"
    assert len(claude.calls) == 1


def test_haiku_calls_skip_the_fallback_beta(tiers):
    claude = FakeClaude(reply(Answer(value="ok")), reply(Answer(value="ok")))
    use(claude)
    llm.generate(request(task=Task.VERIFY_NOTES))
    llm.generate(request(task=Task.NOTES))
    assert "fallbacks" not in claude.calls[0] and claude.calls[0]["model"] == "claude-haiku-5-5"
    assert claude.calls[1]["betas"] == [FALLBACK_BETA]


# --- deduplication -------------------------------------------------------------------------


def test_identical_request_is_served_from_the_response_cache(cache):
    claude = FakeClaude(reply(Answer(value="first")))
    use(claude)

    first = llm.generate(request())
    second = llm.generate(request())  # e.g. the same lecture file uploaded by another student

    assert len(claude.calls) == 1
    assert second.from_cache and second.output.value == "first" and second.cost_usd == 0
    assert not first.from_cache
    summary = ledger.summary()
    assert summary["calls"] == 2 and summary["dedup_hits"] == 1


def test_cache_key_covers_content_model_and_schema():
    base = request_key(request(), "claude", "m")
    assert base == request_key(request(), "claude", "m")
    assert base != request_key(request(text="other"), "claude", "m")
    assert base != request_key(request(), "claude", "other-model")
    assert base != request_key(request(task=Task.CARDS), "claude", "m")


def test_corrupt_cache_entries_are_ignored(tmp_path):
    cache = ResponseCache(tmp_path)
    cache.put("ab" + "0" * 62, {"x": 1})
    assert cache.get("ab" + "0" * 62) == {"x": 1}
    (tmp_path / "ab" / ("ab" + "0" * 62 + ".json")).write_text("{not json", encoding="utf-8")
    assert cache.get("ab" + "0" * 62) is None
    assert cache.get("cd" + "0" * 62) is None


def test_stale_cache_entry_falls_through_to_the_api(cache):
    use(FakeClaude(reply(Answer(value="fresh"))))
    req = request()
    r = route(starting_tier(req.task, None))
    llm.response_cache().put(request_key(req, r.provider, r.model), {"model": "m", "output": {}})
    assert llm.generate(req).output.value == "fresh"


def test_animation_build_slides_are_sent_once():
    deck = slides(
        "Heaps", "Heaps\n- complete tree", "Heaps\n- complete tree\n- min at root", "Sorting"
    )
    groups = dedupe_slides(deck.slides)
    assert [(s.slide, numbers) for s, numbers in groups] == [(3, [1, 2, 3]), (4, [4])]
    text = "\n".join(b.text for b in source_blocks(deck) if isinstance(b, Text))
    assert '<slide n="3" same_as="1-2">' in text and '<slide n="1"' not in text


def test_slides_with_different_notes_or_no_text_are_not_merged():
    deck = ExtractionResult(
        kind=SourceKind.SLIDES,
        slides=[
            ExtractedSlide(slide=1, text="Heaps", speaker_notes="intro"),
            ExtractedSlide(slide=2, text="Heaps more", speaker_notes="different"),
            ExtractedSlide(slide=3, text=""),
            ExtractedSlide(slide=4, text=""),
        ],
    )
    assert len(dedupe_slides(deck.slides)) == 4


# --- batch ---------------------------------------------------------------------------------


class FakeBatches:
    def __init__(self, outcomes: dict):
        self.outcomes = outcomes  # custom_id -> ("succeeded", json) | ("errored", None)
        self.created: list = []
        self.polls = 0

    def create(self, requests):
        self.created = requests
        return SimpleNamespace(id="batch_1")

    def retrieve(self, batch_id):
        self.polls += 1
        return SimpleNamespace(processing_status="ended" if self.polls > 1 else "in_progress")

    def results(self, batch_id):
        for custom_id, (kind, text) in self.outcomes.items():
            if kind == "succeeded":
                message = SimpleNamespace(
                    content=[SimpleNamespace(type="text", text=text)],
                    stop_reason="end_turn",
                    model="claude-sonnet-5-5",
                    usage=SimpleNamespace(
                        input_tokens=1000,
                        output_tokens=1000,
                        cache_read_input_tokens=0,
                        cache_creation_input_tokens=0,
                    ),
                )
                yield SimpleNamespace(
                    custom_id=custom_id, result=SimpleNamespace(type=kind, message=message)
                )
            else:
                yield SimpleNamespace(custom_id=custom_id, result=SimpleNamespace(type=kind))


def test_batch_submits_uncached_requests_and_retries_failures_in_realtime(tiers, cache):
    batches = FakeBatches({"a": ("succeeded", '{"value": "A"}'), "b": ("errored", None)})
    claude = FakeClaude(reply(Answer(value="B-realtime")))
    claude.messages = SimpleNamespace(batches=batches)
    use(claude)

    sleeps = []
    results = llm.run_batch(
        {"a": request(text="lecture A"), "b": request(text="lecture B")}, sleep=sleeps.append
    )

    assert results["a"].output.value == "A" and results["a"].batch
    assert results["a"].cost_usd == pytest.approx((1000 * 2 + 1000 * 10) / 1e6 * 0.5)
    assert results["b"].output.value == "B-realtime" and not results["b"].batch
    assert len(sleeps) == 1
    params = batches.created[0]["params"]
    assert params["output_config"]["format"]["type"] == "json_schema"
    assert "fallbacks" not in params
    assert params["messages"][0]["content"][0]["cache_control"] == {
        "type": "ephemeral",
        "ttl": "1h",
    }

    # second run: both answers are cached now, nothing is submitted
    batches.created = []
    again = llm.run_batch({"a": request(text="lecture A"), "b": request(text="lecture B")})
    assert again["a"].from_cache and again["b"].from_cache and batches.created == []


def test_batch_on_free_profile_runs_requests_one_by_one(monkeypatch):
    monkeypatch.setattr(settings, "llm_profile", "free")
    gemini = FakeGemini(gemini_reply('{"value": "x"}'), gemini_reply('{"value": "y"}'))
    llm.set_providers({"gemini": GeminiProvider(gemini, sleep=lambda s: None)})
    results = llm.run_batch({"1": request(text="one"), "2": request(text="two")})
    assert {k: v.output.value for k, v in results.items()} == {"1": "x", "2": "y"}


# --- cost ----------------------------------------------------------------------------------


def test_cost_estimate_includes_cache_and_batch_discount():
    usage = Usage(input_tokens=1_000_000, output_tokens=100_000, cache_read_tokens=1_000_000)
    # Sonnet 5.5: $2 in + $1 out + $0.10 cache read
    assert estimate_cost("claude-sonnet-5-5", usage) == pytest.approx(3.10)
    assert estimate_cost("claude-sonnet-5-5", usage, batch=True) == pytest.approx(1.55)
    writes = Usage(cache_write_tokens=1_000_000)
    assert estimate_cost("claude-opus-5-5", writes, cache_ttl="1h") == pytest.approx(8.0)
    assert estimate_cost("gemini-flash-latest", usage) == 0.0


# --- Gemini provider -----------------------------------------------------------------------


class FakeGemini:
    def __init__(self, *responses):
        self.responses = list(responses)
        self.calls: list[dict] = []
        self.models = SimpleNamespace(generate_content=self._generate)

    def _generate(self, **kwargs):
        self.calls.append(kwargs)
        item = self.responses.pop(0)
        if isinstance(item, Exception):
            raise item
        return item


def gemini_reply(text, finish="STOP", parsed=None):
    return SimpleNamespace(
        parsed=parsed,
        text=text,
        candidates=[SimpleNamespace(finish_reason=SimpleNamespace(name=finish))],
        usage_metadata=SimpleNamespace(
            prompt_token_count=100, candidates_token_count=20, cached_content_token_count=60
        ),
        model_version="gemini-flash-test",
    )


def test_gemini_returns_structured_output_for_free():
    gemini = FakeGemini(gemini_reply('{"value": "hi"}'))
    result = GeminiProvider(gemini).run(request(), "gemini-flash-latest", Tier.STANDARD)
    assert result.output == Answer(value="hi") and result.cost_usd == 0.0
    assert result.usage.cache_read_tokens == 60 and result.model == "gemini-flash-test"
    config = gemini.calls[0]["config"]
    assert config.response_mime_type == "application/json" and config.response_schema is Answer


def test_gemini_retries_rate_limits_then_gives_a_clear_error():
    limited = genai_errors.ClientError(429, {"error": {"message": "quota"}})
    sleeps = []
    gemini = FakeGemini(limited, gemini_reply('{"value": "ok"}'))
    GeminiProvider(gemini, sleep=sleeps.append).run(request(), "m", Tier.FAST)
    assert sleeps == [15]

    gemini = FakeGemini(*[limited] * gemini_module.MAX_ATTEMPTS)
    with pytest.raises(GenerationError, match="quota"):
        GeminiProvider(gemini, sleep=lambda s: None).run(request(), "m", Tier.FAST)


def test_gemini_retries_overload_with_a_longer_backoff():
    overloaded = genai_errors.ServerError(503, {"error": {"message": "model overloaded"}})
    sleeps = []
    gemini = FakeGemini(overloaded, overloaded, gemini_reply('{"value": "ok"}'))
    result = GeminiProvider(gemini, sleep=sleeps.append).run(request(), "m", Tier.FAST)
    assert result.output == Answer(value="ok")
    assert sleeps == [5, 15]

    sleeps.clear()
    gemini = FakeGemini(*[overloaded] * gemini_module.MAX_ATTEMPTS)
    with pytest.raises(GenerationError, match="overloaded or unavailable"):
        GeminiProvider(gemini, sleep=sleeps.append).run(request(), "m", Tier.FAST)
    assert sleeps == [5, 15, 30, 60]


@pytest.mark.parametrize(
    "dropped",
    [
        httpx.RemoteProtocolError("Server disconnected without sending a response."),
        httpx.ConnectError("connection refused"),
        ConnectionResetError("reset by peer"),
    ]
    + ([httpx2.RemoteProtocolError("Server disconnected")] if httpx2 else []),
)
def test_gemini_retries_dropped_connections(dropped):
    sleeps = []
    gemini = FakeGemini(dropped, gemini_reply('{"value": "ok"}'))
    result = GeminiProvider(gemini, sleep=sleeps.append).run(request(), "m", Tier.FAST)
    assert result.output == Answer(value="ok") and sleeps == [5]

    gemini = FakeGemini(*[dropped] * gemini_module.MAX_ATTEMPTS)
    with pytest.raises(GenerationError, match="Could not reach Gemini"):
        GeminiProvider(gemini, sleep=lambda s: None).run(request(), "m", Tier.FAST)


def test_gemini_does_not_retry_bad_requests():
    bad = genai_errors.ClientError(400, {"error": {"message": "invalid schema"}})
    gemini = FakeGemini(bad, gemini_reply('{"value": "never"}'))
    with pytest.raises(GenerationError, match=r"rejected the request \(400\)"):
        GeminiProvider(gemini, sleep=lambda s: None).run(request(), "m", Tier.FAST)
    assert len(gemini.calls) == 1


@pytest.mark.parametrize(
    ("response", "message"),
    [
        (gemini_reply("", finish="MAX_TOKENS"), "too long"),
        (gemini_reply("", finish="SAFETY"), "declined"),
        (gemini_reply("not json"), "expected format"),
        (genai_errors.ClientError(403, {"error": {"message": "bad key"}}), "key"),
    ],
)
def test_gemini_errors_are_mapped(response, message):
    with pytest.raises(GenerationError, match=message):
        GeminiProvider(FakeGemini(response)).run(request(), "m", Tier.FAST)


def test_missing_gemini_key_is_a_clear_error(monkeypatch):
    from app.llm.providers import gemini as gemini_module

    gemini_module.default_client.cache_clear()
    monkeypatch.setattr(settings, "gemini_api_key", "")
    with pytest.raises(GenerationError, match="GEMINI_API_KEY"):
        GeminiProvider().run(request(), "m", Tier.FAST)


def test_claude_provider_reports_usage_and_cost(tiers):
    claude = FakeClaude(reply(Answer(value="ok"), model="claude-sonnet-5-5"))
    result = ClaudeProvider(claude).run(request(), "claude-sonnet-5-5", Tier.STANDARD)
    assert result.usage.input_tokens == 10 and result.cost_usd == pytest.approx(
        (10 * 2 + 5 * 10) / 1e6
    )


def daily_quota_error():
    return genai_errors.ClientError(
        429,
        {
            "error": {
                "message": "quota",
                "details": [
                    {
                        "violations": [
                            {"quotaId": "GenerateRequestsPerDayPerProjectPerModel-FreeTier"}
                        ]
                    },
                    {"retryDelay": "9643s"},
                ],
            }
        },
    )


def test_gemini_daily_quota_fails_fast_without_retrying():
    sleeps = []
    gemini = FakeGemini(daily_quota_error())
    with pytest.raises(llm.QuotaExhausted, match="daily quota for m "):
        GeminiProvider(gemini, sleep=sleeps.append).run(request(), "m", Tier.STANDARD)
    assert sleeps == [] and len(gemini.calls) == 1
    assert gemini_module.is_daily_quota(daily_quota_error())
    per_minute = genai_errors.ClientError(
        429, {"error": {"details": [{"violations": [{"quotaId": "PerMinutePerProject"}]}]}}
    )
    assert not gemini_module.is_daily_quota(per_minute)


def test_quota_errors_carry_code_and_retry_at():
    """Issue #128: daily quota -> next midnight US Pacific; per-minute -> Gemini's delay."""
    from datetime import UTC, datetime

    from app.llm.errors import next_pacific_midnight

    # Winter (PST, UTC-8) and summer (PDT, UTC-7); just before and after local midnight.
    assert next_pacific_midnight(datetime(2026, 12, 5, 20, 0, tzinfo=UTC)) == datetime(
        2026, 12, 6, 8, 0, tzinfo=UTC
    )
    assert next_pacific_midnight(datetime(2026, 12, 6, 7, 59, tzinfo=UTC)) == datetime(
        2026, 12, 6, 8, 0, tzinfo=UTC
    )
    assert next_pacific_midnight(datetime(2026, 7, 1, 12, 0, tzinfo=UTC)) == datetime(
        2026, 7, 2, 7, 0, tzinfo=UTC
    )

    with pytest.raises(llm.QuotaExhausted) as daily:
        GeminiProvider(FakeGemini(daily_quota_error()), sleep=lambda s: None).run(
            request(), "m", Tier.STANDARD
        )
    assert daily.value.code == "quota_exceeded"
    assert daily.value.retry_at == next_pacific_midnight().replace(microsecond=0)

    per_minute = genai_errors.ClientError(
        429,
        {
            "error": {
                "details": [
                    {"violations": [{"quotaId": "PerMinutePerProject"}]},
                    {"@type": "type.googleapis.com/google.rpc.RetryInfo", "retryDelay": "37s"},
                ]
            }
        },
    )
    gemini = FakeGemini(*[per_minute] * gemini_module.MAX_ATTEMPTS)
    before = datetime.now(UTC)
    with pytest.raises(llm.QuotaExceeded) as minute:
        GeminiProvider(gemini, sleep=lambda s: None).run(request(), "m", Tier.STANDARD)
    assert not isinstance(minute.value, llm.QuotaExhausted)  # no switch to a lighter model
    assert minute.value.code == "quota_exceeded"
    wait = (minute.value.retry_at - before).total_seconds()
    assert 35 <= wait <= 40


def test_daily_quota_on_one_model_falls_back_to_the_fast_model(monkeypatch):
    monkeypatch.setattr(settings, "llm_profile", "free")
    monkeypatch.setattr(settings, "gemini_fast_model", "lite")
    monkeypatch.setattr(settings, "gemini_standard_model", "flash")
    monkeypatch.setattr(settings, "gemini_premium_model", "flash")
    gemini = FakeGemini(daily_quota_error(), gemini_reply('{"value": "ok"}'))
    llm.set_providers({"gemini": GeminiProvider(gemini, sleep=lambda s: None)})

    result = llm.generate(request())  # a standard-tier task
    assert result.output.value == "ok" and result.tier == Tier.FAST
    assert [c["model"] for c in gemini.calls] == ["flash", "lite"]

    # Every model out of quota: fast fails, escalation tries premium (its own quota), then
    # the error reaches the caller.
    gemini = FakeGemini(daily_quota_error(), daily_quota_error())
    llm.set_providers({"gemini": GeminiProvider(gemini, sleep=lambda s: None)})
    with pytest.raises(llm.QuotaExceeded, match="daily quota"):
        llm.generate(request(task=Task.VERIFY_NOTES))
    assert [c["model"] for c in gemini.calls] == ["lite", "flash"]


def test_a_closed_gemini_client_is_rebuilt_and_the_request_retried(monkeypatch):
    """Issue #105: 'Cannot send a request, as the client has been closed.'"""
    closed = RuntimeError("Cannot send a request, as the client has been closed.")
    built = []

    def make_client(api_key):
        fake = FakeGemini(closed) if not built else FakeGemini(gemini_reply('{"value": "ok"}'))
        built.append(fake)
        return fake

    monkeypatch.setattr(settings, "gemini_api_key", "test-key")
    monkeypatch.setattr(gemini_module.genai, "Client", make_client)
    gemini_module.default_client.cache_clear()
    sleeps = []
    try:
        result = GeminiProvider(sleep=sleeps.append).run(request(), "m", Tier.STANDARD)
    finally:
        gemini_module.default_client.cache_clear()
    assert result.output.value == "ok"
    assert len(built) == 2 and sleeps == []  # a fresh client, retried at once

    # An injected client that stays closed: a clear, retryable GenerationError.
    stuck = FakeGemini(*[closed] * gemini_module.MAX_ATTEMPTS)
    with pytest.raises(GenerationError, match="connection was closed"):
        GeminiProvider(stuck, sleep=lambda s: None).run(request(), "m", Tier.FAST)
    # Other RuntimeErrors are real bugs and are not swallowed.
    with pytest.raises(RuntimeError, match="other"):
        GeminiProvider(FakeGemini(RuntimeError("other")), sleep=lambda s: None).run(
            request(), "m", Tier.FAST
        )


def test_claude_rate_limit_is_quota_exceeded_with_retry_after(tiers):
    """Issue #128: Claude's 429 -> quota_exceeded, retry_at from the retry-after header."""
    from datetime import UTC, datetime

    import anthropic
    import httpx

    def rate_limited(headers):
        response = httpx.Response(
            429, headers=headers, request=httpx.Request("POST", "https://api.anthropic.com")
        )
        return anthropic.RateLimitError("rate limited", response=response, body=None)

    before = datetime.now(UTC)
    with pytest.raises(llm.QuotaExceeded) as err:
        ClaudeProvider(FakeClaude(rate_limited({"retry-after": "120"}))).run(
            request(), "claude-haiku-5-5", Tier.FAST
        )
    assert err.value.code == "quota_exceeded"
    assert 115 <= (err.value.retry_at - before).total_seconds() <= 125

    with pytest.raises(llm.QuotaExceeded) as err:  # no header: about a minute
        ClaudeProvider(FakeClaude(rate_limited({}))).run(request(), "claude-haiku-5-5", Tier.FAST)
    assert 55 <= (err.value.retry_at - before).total_seconds() <= 65


def _gemini_tiers(monkeypatch):
    monkeypatch.setattr(settings, "llm_profile", "free")
    monkeypatch.setattr(settings, "gemini_fast_model", "lite")
    monkeypatch.setattr(settings, "gemini_standard_model", "flash")
    monkeypatch.setattr(settings, "gemini_premium_model", "flash")


def test_a_hanging_model_hands_over_to_the_fast_model_at_once(monkeypatch):
    """Issue #185: a timeout on a standard model is not retried for minutes."""
    _gemini_tiers(monkeypatch)
    sleeps = []
    hang = httpx.ReadTimeout("timed out")
    gemini = FakeGemini(hang, gemini_reply('{"value": "ok"}'))
    llm.set_providers({"gemini": GeminiProvider(gemini, sleep=sleeps.append)})

    result = llm.generate(request())
    assert result.output.value == "ok" and result.tier == Tier.FAST
    assert [c["model"] for c in gemini.calls] == ["flash", "lite"] and sleeps == []
    assert gemini.calls[0]["config"].http_options.timeout == int(settings.gemini_timeout_sec * 1000)


def test_lasting_overload_hands_over_after_one_retry(monkeypatch):
    _gemini_tiers(monkeypatch)
    sleeps = []
    overloaded = genai_errors.ServerError(503, {"error": {"message": "model overloaded"}})
    gemini = FakeGemini(overloaded, overloaded, gemini_reply('{"value": "ok"}'))
    llm.set_providers({"gemini": GeminiProvider(gemini, sleep=sleeps.append)})

    result = llm.generate(request())
    assert result.tier == Tier.FAST and sleeps == [5]
    assert [c["model"] for c in gemini.calls] == ["flash", "flash", "lite"]


def test_the_fast_model_keeps_retrying_when_it_hangs(monkeypatch):
    """No lighter model below fast: it retries with backoff, then gives a clear error."""
    _gemini_tiers(monkeypatch)
    hang = httpx.ReadTimeout("timed out")
    gemini = FakeGemini(hang, gemini_reply('{"value": "ok"}'))
    result = GeminiProvider(gemini, sleep=lambda s: None).run(request(), "lite", Tier.FAST)
    assert result.output.value == "ok" and len(gemini.calls) == 2
