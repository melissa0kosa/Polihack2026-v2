class GenerationError(Exception):
    """Maps to the contract error code `generation_failed` (docs/contracts.md 3.6)."""

    code = "generation_failed"

    def __init__(self, message: str):
        super().__init__(message)
        self.message = message
