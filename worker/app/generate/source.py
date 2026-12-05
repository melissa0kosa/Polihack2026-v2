"""Turns an ExtractionResult into Claude content blocks (the lecture "source").

The source block list is identical for every generation step of a lecture (notes,
verification, cards), and the last block carries `cache_control`, so later calls on the
same lecture read it from the prompt cache.
"""

import base64

from app.extract import ExtractionResult, SourceKind

# Slides with less text than this get their image attached, so Claude can read
# diagrams, formulas and scanned pages.
LOW_TEXT_CHARS = 80
MAX_IMAGES = 20


def source_blocks(extraction: ExtractionResult) -> list[dict]:
    if extraction.kind == SourceKind.SLIDES:
        blocks = _slide_blocks(extraction)
    else:
        blocks = [{"type": "text", "text": _transcript_text(extraction)}]
    blocks[-1] = {**blocks[-1], "cache_control": {"type": "ephemeral"}}
    return blocks


def describe_source(extraction: ExtractionResult) -> str:
    """One line telling Claude how to cite this source."""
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


def _slide_blocks(extraction: ExtractionResult) -> list[dict]:
    blocks: list[dict] = [{"type": "text", "text": "<slides>"}]
    images_left = MAX_IMAGES
    for slide in extraction.slides:
        parts = [f'<slide n="{slide.slide}">', slide.text or "(no text on this slide)"]
        if slide.speaker_notes:
            parts.append(f"<speaker_notes>\n{slide.speaker_notes}\n</speaker_notes>")
        parts.append("</slide>")
        blocks.append({"type": "text", "text": "\n".join(parts)})

        needs_image = len(slide.text.strip()) < LOW_TEXT_CHARS
        if needs_image and images_left > 0 and slide.image_path and slide.image_path.exists():
            data = base64.standard_b64encode(slide.image_path.read_bytes()).decode("ascii")
            blocks.append({"type": "text", "text": f"Image of slide {slide.slide}:"})
            blocks.append(
                {
                    "type": "image",
                    "source": {"type": "base64", "media_type": "image/png", "data": data},
                }
            )
            images_left -= 1
    blocks.append({"type": "text", "text": "</slides>"})
    return blocks


def _transcript_text(extraction: ExtractionResult) -> str:
    lines = [f"[t={s.start_sec:.1f}-{s.end_sec:.1f}] {s.text}" for s in extraction.segments]
    return "<transcript>\n" + "\n".join(lines) + "\n</transcript>"
