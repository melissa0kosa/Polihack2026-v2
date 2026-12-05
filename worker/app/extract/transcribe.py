"""Speech-to-text through an OpenAI-compatible `/audio/transcriptions` endpoint.

Works with OpenAI (`whisper-1`) and Groq (`whisper-large-v3-turbo`), both of which
return segment timestamps with `response_format=verbose_json`.
"""

import logging
import time
from pathlib import Path

import httpx

from app.config import settings
from app.extract.media import AudioChunk
from app.extract.models import ExtractionError, ExtractionErrorCode, TranscriptSegment

log = logging.getLogger(__name__)

MAX_ATTEMPTS = 3
RETRY_STATUS = {408, 409, 429, 500, 502, 503, 504}

# Whisper's verbose_json reports the language as an English name.
_LANGUAGE_CODES = {
    "english": "en",
    "romanian": "ro",
    "moldavian": "ro",
    "moldovan": "ro",
    "arabic": "ar",
    "hindi": "hi",
    "german": "de",
    "french": "fr",
    "spanish": "es",
    "italian": "it",
    "portuguese": "pt",
    "turkish": "tr",
    "russian": "ru",
    "ukrainian": "uk",
    "hungarian": "hu",
    "polish": "pl",
    "dutch": "nl",
    "chinese": "zh",
    "japanese": "ja",
    "korean": "ko",
    "indonesian": "id",
    "malay": "ms",
    "urdu": "ur",
    "persian": "fa",
    "hebrew": "he",
    "bengali": "bn",
    "vietnamese": "vi",
    "greek": "el",
    "czech": "cs",
    "swedish": "sv",
}


def language_code(name: str | None) -> str | None:
    """'romanian' -> 'ro'. Short codes pass through; unknown names give None."""
    if not name:
        return None
    name = name.strip().lower()
    if len(name) in (2, 3) and name.isalpha():
        return name
    return _LANGUAGE_CODES.get(name)


class Transcriber:
    def __init__(self, client: httpx.Client | None = None, sleep=time.sleep):
        self._client = client or httpx.Client(timeout=httpx.Timeout(300, connect=15))
        self._sleep = sleep

    def transcribe(
        self, chunks: list[AudioChunk], language: str | None = None
    ) -> tuple[list[TranscriptSegment], str | None]:
        """Transcribe chunks in order; segment times are offset to the full recording."""
        if not settings.transcription_api_key:
            raise ExtractionError(
                ExtractionErrorCode.TRANSCRIPTION_FAILED,
                "TRANSCRIPTION_API_KEY is not set in the worker environment.",
            )
        segments: list[TranscriptSegment] = []
        detected: str | None = None
        for chunk in chunks:
            body = self._request(chunk.path, language)
            detected = detected or language_code(body.get("language"))
            for seg in body.get("segments") or []:
                text = (seg.get("text") or "").strip()
                if not text:
                    continue
                start = chunk.start_sec + float(seg.get("start", 0))
                end = chunk.start_sec + float(seg.get("end", seg.get("start", 0)))
                segments.append(
                    TranscriptSegment(start_sec=start, end_sec=max(start, end), text=text)
                )
            if not body.get("segments") and (body.get("text") or "").strip():
                # Provider returned text without timestamps: keep it as one segment.
                segments.append(
                    TranscriptSegment(
                        start_sec=chunk.start_sec,
                        end_sec=chunk.start_sec + float(body.get("duration") or 0),
                        text=body["text"].strip(),
                    )
                )
        return segments, detected

    def _request(self, path: Path, language: str | None) -> dict:
        data = {
            "model": settings.transcription_model,
            "response_format": "verbose_json",
            "timestamp_granularities[]": "segment",
        }
        if language and language != "auto":
            data["language"] = language

        url = settings.transcription_api_url.rstrip("/") + "/audio/transcriptions"
        headers = {"Authorization": f"Bearer {settings.transcription_api_key}"}
        last_error = ""
        for attempt in range(1, MAX_ATTEMPTS + 1):
            try:
                with path.open("rb") as f:
                    response = self._client.post(
                        url, headers=headers, data=data, files={"file": (path.name, f)}
                    )
            except httpx.HTTPError as exc:
                last_error = f"network error: {exc}"
            else:
                if response.status_code == 200:
                    try:
                        return response.json()
                    except ValueError as exc:
                        raise ExtractionError(
                            ExtractionErrorCode.TRANSCRIPTION_FAILED,
                            "Transcription service returned invalid JSON.",
                        ) from exc
                last_error = f"HTTP {response.status_code}: {response.text[:200]}"
                if response.status_code not in RETRY_STATUS:
                    break
            if attempt < MAX_ATTEMPTS:
                log.warning("Transcription attempt %d failed (%s), retrying", attempt, last_error)
                self._sleep(2**attempt)

        raise ExtractionError(
            ExtractionErrorCode.TRANSCRIPTION_FAILED, f"Transcription failed: {last_error}"
        )
