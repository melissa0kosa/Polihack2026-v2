"""Turns an ExtractionResult into provider-neutral content blocks (the lecture "source").

The block list is identical for every generation step of a lecture (notes, verification,
cards), so providers with prompt caching read it from the cache after the first call.
Runs of near-identical slides (animation builds exported to PDF) are sent once.
"""

from app.extract import ExtractedSlide, ExtractionResult, SourceKind
from app.extract.text import clean_text
from app.llm import Block, Image, Text

# Slides with less text than this get their image attached, so the model can read
# diagrams, formulas and scanned pages.
LOW_TEXT_CHARS = 80
MAX_IMAGES = 20


def source_blocks(extraction: ExtractionResult) -> list[Block]:
    if extraction.kind == SourceKind.SLIDES:
        return _slide_blocks(extraction)
    return [Text(_transcript_text(extraction))]


def describe_source(extraction: ExtractionResult) -> str:
    """One line telling the model how to cite this source."""
    if extraction.kind == SourceKind.SLIDES:
        return (
            f"The source is a slide deck with {len(extraction.slides)} slides. Cite with "
            '"slide" (1-based slide number) and leave "start_sec"/"end_sec" null.'
        )
    return (
        f"The source is a lecture transcript of {round(extraction.duration_sec or 0)} seconds. "
        'Cite with "start_sec" and "end_sec" copied from the [t=start-end] markers of the '
        'lines you used, and leave "slide" null.'
    )


def dedupe_slides(slides: list[ExtractedSlide]) -> list[tuple[ExtractedSlide, list[int]]]:
    """Collapse runs of consecutive slides where each one only adds to the previous one.

    Returns (slide to send, all slide numbers it stands for). The last slide of a run is
    kept: in an animation build it is the most complete one.
    """
    groups: list[tuple[ExtractedSlide, list[int]]] = []
    for slide in slides:
        if groups and _is_build_of(groups[-1][0], slide):
            groups[-1] = (slide, [*groups[-1][1], slide.slide])
        else:
            groups.append((slide, [slide.slide]))
    return groups


def _is_build_of(previous: ExtractedSlide, current: ExtractedSlide) -> bool:
    before, after = _norm(previous.text), _norm(current.text)
    if not before or not after:
        return False  # image-only slides are never merged: they may differ visually
    return after.startswith(before) and previous.speaker_notes.strip() in current.speaker_notes


def _norm(text: str) -> str:
    return " ".join(clean_text(text).lower().split())


def _slide_blocks(extraction: ExtractionResult) -> list[Block]:
    blocks: list[Block] = [Text("<slides>")]
    images_left = MAX_IMAGES
    for slide, numbers in dedupe_slides(extraction.slides):
        same = f' same_as="{numbers[0]}-{numbers[-2]}"' if len(numbers) > 1 else ""
        parts = [f'<slide n="{slide.slide}"{same}>', slide.text or "(no text on this slide)"]
        if slide.speaker_notes:
            parts.append(f"<speaker_notes>\n{slide.speaker_notes}\n</speaker_notes>")
        parts.append("</slide>")
        blocks.append(Text("\n".join(parts)))

        needs_image = len(slide.text.strip()) < LOW_TEXT_CHARS
        if needs_image and images_left > 0 and slide.image_path and slide.image_path.exists():
            blocks.append(Text(f"Image of slide {slide.slide}:"))
            blocks.append(Image(slide.image_path.read_bytes()))
            images_left -= 1
    blocks.append(Text("</slides>"))
    return blocks


def _transcript_text(extraction: ExtractionResult) -> str:
    lines = [f"[t={s.start_sec:.1f}-{s.end_sec:.1f}] {s.text}" for s in extraction.segments]
    return "<transcript>\n" + "\n".join(lines) + "\n</transcript>"
