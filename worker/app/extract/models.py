"""Internal result of extracting a lecture file.

This is the worker-internal input to note / card generation (#20, #21). It is not part
of docs/contracts.md, but its numbering follows the contract: slides are 1-based and
transcript times are seconds from the start of the recording, so generated citations
(`slide`, `start_sec`, `end_sec`) can point straight at these items.
"""

from enum import StrEnum
from pathlib import Path

from pydantic import BaseModel, Field


class ExtractionErrorCode(StrEnum):
    """Subset of the error codes in docs/contracts.md section 3.6."""

    UNSUPPORTED_FILE_TYPE = "unsupported_file_type"
    EXTRACTION_FAILED = "extraction_failed"
    TRANSCRIPTION_FAILED = "transcription_failed"


class ExtractionError(Exception):
    def __init__(self, code: ExtractionErrorCode, message: str):
        super().__init__(message)
        self.code = code
        self.message = message


class SourceKind(StrEnum):
    SLIDES = "slides"  # PDF or PPTX
    RECORDING = "recording"  # audio or video


class ExtractedSlide(BaseModel):
    slide: int = Field(ge=1, description="1-based slide / page number")
    text: str = ""
    speaker_notes: str = ""
    image_path: Path | None = None


class TranscriptSegment(BaseModel):
    start_sec: float = Field(ge=0)
    end_sec: float = Field(ge=0)
    text: str


class ExtractionResult(BaseModel):
    kind: SourceKind
    slides: list[ExtractedSlide] = []
    segments: list[TranscriptSegment] = []
    duration_sec: float | None = None
    source_language: str | None = None  # BCP-47, when known

    @property
    def slide_count(self) -> int | None:
        return len(self.slides) if self.kind == SourceKind.SLIDES else None

    @property
    def estimated_minutes(self) -> int:
        """Study time for a first pass (docs/contracts.md, Lecture.estimated_minutes)."""
        slides = self.slide_count or 0
        minutes = (self.duration_sec or 0) / 60
        return max(15, round(2 * slides + 1.5 * minutes))

    @property
    def is_empty(self) -> bool:
        # Slide images count as content: scanned slides are read from the image in #20.
        has_slides = any(
            s.text.strip() or s.speaker_notes.strip() or s.image_path for s in self.slides
        )
        has_speech = any(seg.text.strip() for seg in self.segments)
        return not (has_slides or has_speech)
