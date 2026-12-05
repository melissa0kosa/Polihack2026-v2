"""Extraction pipeline: lecture file -> slide text/images or a timestamped transcript."""

import logging
import shutil
from pathlib import Path

from app.config import settings
from app.extract.media import prepare_audio
from app.extract.models import (
    ExtractedSlide,
    ExtractionError,
    ExtractionErrorCode,
    ExtractionResult,
    SourceKind,
    TranscriptSegment,
)
from app.extract.pdf import extract_pdf
from app.extract.pptx import extract_pptx
from app.extract.transcribe import Transcriber

__all__ = [
    "ExtractedSlide",
    "ExtractionError",
    "ExtractionErrorCode",
    "ExtractionResult",
    "SourceKind",
    "TranscriptSegment",
    "SUPPORTED_MIME_TYPES",
    "extract_file",
]

log = logging.getLogger(__name__)

PDF = "application/pdf"
PPTX = "application/vnd.openxmlformats-officedocument.presentationml.presentation"
MEDIA = {"audio/mpeg", "audio/mp4", "audio/ogg", "audio/wav", "video/mp4"}

# docs/contracts.md section 3.2
SUPPORTED_MIME_TYPES = {PDF, PPTX, *MEDIA}


def extract_file(
    path: Path,
    mime_type: str,
    work_dir: Path,
    *,
    language: str | None = None,
    delete_source: bool = False,
    transcriber: Transcriber | None = None,
) -> ExtractionResult:
    """Extract one lecture file.

    - `work_dir`: per-lecture folder. Slide PNGs are kept in `work_dir/slides/{n}.png`;
      temporary audio goes to `work_dir/audio/` and is always deleted.
    - `delete_source`: delete the uploaded file afterwards, also on failure (the worker
      keeps only extracted text and slide images).
    """
    mime_type = mime_type.split(";")[0].strip().lower()
    if mime_type not in SUPPORTED_MIME_TYPES:
        raise ExtractionError(
            ExtractionErrorCode.UNSUPPORTED_FILE_TYPE, f"Unsupported file type: {mime_type}"
        )
    if not path.is_file() or path.stat().st_size == 0:
        raise ExtractionError(ExtractionErrorCode.EXTRACTION_FAILED, "The file is empty.")

    try:
        if mime_type == PDF:
            result = extract_pdf(path, work_dir / "slides")
        elif mime_type == PPTX:
            result = extract_pptx(path, work_dir / "slides")
        else:
            result = _extract_recording(path, work_dir / "audio", language, transcriber)
    finally:
        if delete_source:
            try:
                path.unlink(missing_ok=True)
            except OSError as exc:  # e.g. still open on Windows: never hide the real error
                log.warning("Could not delete %s: %s", path.name, exc)

    if result.is_empty:
        what = "speech" if result.kind == SourceKind.RECORDING else "slide content"
        raise ExtractionError(
            ExtractionErrorCode.EXTRACTION_FAILED, f"No {what} found in the file."
        )
    return result


def _extract_recording(
    path: Path, audio_dir: Path, language: str | None, transcriber: Transcriber | None
) -> ExtractionResult:
    try:
        chunks, duration = prepare_audio(path, audio_dir, settings.transcription_chunk_sec)
        segments, detected = (transcriber or Transcriber()).transcribe(chunks, language)
    finally:
        shutil.rmtree(audio_dir, ignore_errors=True)
    source_language = detected or (language if language and language != "auto" else None)
    return ExtractionResult(
        kind=SourceKind.RECORDING,
        segments=segments,
        duration_sec=duration,
        source_language=source_language,
    )
