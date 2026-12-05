"""Split an extracted lecture into searchable chunks (issue #72).

Slides: one chunk per slide (animation builds collapsed into their last, most complete
slide), with speaker notes, split when very long. Recordings: consecutive transcript
segments grouped into windows of about 45 seconds, so timestamp citations stay precise.
Every chunk carries a context label ("Lecture 7 - Heaps, slide 3"), which is prepended
when embedding so a chunk on its own still says where it comes from (contextual
retrieval).
"""

from uuid import UUID

from pydantic import BaseModel

from app.extract.models import ExtractionResult, SourceKind
from app.generate.source import dedupe_slides

MAX_CHARS = 1800  # long slides / windows are split; ~450 tokens
WINDOW_SEC = 45.0
MIN_CHARS = 20  # shorter slides (title-only, images) are not worth a chunk


class Chunk(BaseModel):
    id: str  # "<lecture_id>:<n>"
    lecture_id: UUID
    label: str
    text: str
    slide: int | None = None
    start_sec: float | None = None
    end_sec: float | None = None

    def embedding_text(self) -> str:
        return f"{self.label}\n{self.text}"


def build_chunks(extraction: ExtractionResult, lecture_id: UUID, title: str) -> list[Chunk]:
    raw: list[dict] = []
    if extraction.kind == SourceKind.SLIDES:
        for slide, _numbers in dedupe_slides(extraction.slides):
            text = slide.text.strip()
            if slide.speaker_notes.strip():
                text = f"{text}\nSpeaker notes: {slide.speaker_notes.strip()}".strip()
            if len(text) < MIN_CHARS:
                continue
            for part in _split(text):
                raw.append(
                    {"label": f"{title}, slide {slide.slide}", "text": part, "slide": slide.slide}
                )
    else:
        window: list = []
        for segment in extraction.segments:
            if not segment.text.strip():
                continue
            if window and (
                segment.end_sec - window[0].start_sec > WINDOW_SEC
                or sum(len(s.text) for s in window) + len(segment.text) > MAX_CHARS
            ):
                raw.append(_window(window, title))
                window = []
            window.append(segment)
        if window:
            raw.append(_window(window, title))

    return [Chunk(id=f"{lecture_id}:{n}", lecture_id=lecture_id, **c) for n, c in enumerate(raw)]


def _window(segments: list, title: str) -> dict:
    start, end = segments[0].start_sec, segments[-1].end_sec
    return {
        "label": f"{title}, {_clock(start)}–{_clock(end)}",
        "text": " ".join(s.text.strip() for s in segments)[: MAX_CHARS * 2],
        "start_sec": start,
        "end_sec": end,
    }


def _split(text: str) -> list[str]:
    if len(text) <= MAX_CHARS:
        return [text]
    parts, current = [], ""
    for line in text.splitlines(keepends=True):
        if current and len(current) + len(line) > MAX_CHARS:
            parts.append(current.strip())
            current = ""
        while len(line) > MAX_CHARS:  # one very long line
            parts.append(line[:MAX_CHARS].strip())
            line = line[MAX_CHARS:]
        current += line
    if current.strip():
        parts.append(current.strip())
    return parts


def _clock(seconds: float) -> str:
    seconds = int(seconds)
    return f"{seconds // 60}:{seconds % 60:02d}"
