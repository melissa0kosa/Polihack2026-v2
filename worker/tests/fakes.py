"""Fake Anthropic client for generation tests (no network, no cost)."""

from types import SimpleNamespace


class FakeClaude:
    """Stands in for anthropic.Anthropic: returns queued responses from beta.messages.parse."""

    def __init__(self, *responses):
        self.responses = list(responses)
        self.calls: list[dict] = []
        self.beta = SimpleNamespace(messages=SimpleNamespace(parse=self._parse))

    def _parse(self, **kwargs):
        self.calls.append(kwargs)
        item = self.responses.pop(0)
        if isinstance(item, Exception):
            raise item
        return item


def reply(parsed, stop_reason="end_turn", model="claude-opus-5-5"):
    return SimpleNamespace(
        parsed_output=parsed,
        stop_reason=stop_reason,
        stop_details=SimpleNamespace(category="cyber") if stop_reason == "refusal" else None,
        model=model,
        usage=SimpleNamespace(input_tokens=10, output_tokens=5, cache_read_input_tokens=0),
        _request_id="req_test",
    )


def use(fake) -> None:
    """Route every Claude call through `fake` (the router picks it up as the claude provider)."""
    from app import llm
    from app.llm.providers.claude import ClaudeProvider

    llm.set_providers({"claude": ClaudeProvider(fake)})


def run_notes(*args, client, **kwargs):
    from app.generate.notes import generate_notes

    use(client)
    return generate_notes(*args, **kwargs)


def run_cards(*args, client, **kwargs):
    from app.generate.cards import generate_cards

    use(client)
    return generate_cards(*args, **kwargs)
