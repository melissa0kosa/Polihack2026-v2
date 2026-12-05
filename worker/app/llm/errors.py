from datetime import UTC, datetime, timedelta
from zoneinfo import ZoneInfo

# Gemini's daily quotas reset at midnight US Pacific time.
_PACIFIC = ZoneInfo("America/Los_Angeles")


class GenerationError(Exception):
    """Maps to the contract error code `generation_failed` (docs/contracts.md 3.6)."""

    code = "generation_failed"

    def __init__(self, message: str):
        super().__init__(message)
        self.message = message


class QuotaExceeded(GenerationError):
    """The provider's quota is used up (contract code `quota_exceeded`, issue #128).
    `retry_at` (UTC) is when the worker expects it back."""

    code = "quota_exceeded"

    def __init__(self, message: str, retry_at: datetime):
        super().__init__(message)
        self.retry_at = retry_at.astimezone(UTC).replace(microsecond=0)


class QuotaExhausted(QuotaExceeded):
    """The model's *daily* quota is used up: retrying within minutes cannot help, but a
    different (lighter) model may still have quota, so the router tries that first."""


class ModelUnavailable(GenerationError):
    """This model hangs or stays overloaded right now (issue #185). A different (lighter)
    model usually still answers, so the router tries that instead of waiting longer."""


def next_pacific_midnight(now: datetime | None = None) -> datetime:
    """When Gemini's daily quotas reset: the next midnight in US Pacific time, in UTC."""
    local = (now or datetime.now(UTC)).astimezone(_PACIFIC)
    tomorrow = (local + timedelta(days=1)).date()
    return datetime(tomorrow.year, tomorrow.month, tomorrow.day, tzinfo=_PACIFIC).astimezone(UTC)


def seconds_from_now(seconds: float, now: datetime | None = None) -> datetime:
    return (now or datetime.now(UTC)) + timedelta(seconds=max(1.0, seconds))
