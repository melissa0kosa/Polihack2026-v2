class GenerationError(Exception):
    """Maps to the contract error code `generation_failed` (docs/contracts.md 3.6)."""

    code = "generation_failed"

    def __init__(self, message: str):
        super().__init__(message)
        self.message = message


class QuotaExhausted(GenerationError):
    """The model's daily quota is used up: retrying within minutes cannot help, but a
    different (lighter) model may still have quota. Still `generation_failed` to clients."""
