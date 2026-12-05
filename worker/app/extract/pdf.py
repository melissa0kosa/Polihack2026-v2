from pathlib import Path

import pymupdf

from app.extract.models import (
    ExtractedSlide,
    ExtractionError,
    ExtractionErrorCode,
    ExtractionResult,
    SourceKind,
)
from app.extract.text import clean_text

# docs/contracts.md section 3.3: slide images are PNG, max 1600 px wide.
MAX_IMAGE_WIDTH = 1600
TARGET_DPI = 150


def extract_pdf(path: Path, slides_dir: Path | None) -> ExtractionResult:
    """Text per page, plus a PNG per page when `slides_dir` is given."""
    try:
        doc = pymupdf.open(path)
    except Exception as exc:  # corrupt or not a PDF
        raise ExtractionError(
            ExtractionErrorCode.EXTRACTION_FAILED, f"Could not open PDF: {exc}"
        ) from exc

    with doc:
        if doc.needs_pass:
            raise ExtractionError(
                ExtractionErrorCode.EXTRACTION_FAILED, "The PDF is password-protected."
            )
        if doc.page_count == 0:
            raise ExtractionError(ExtractionErrorCode.EXTRACTION_FAILED, "The PDF has no pages.")

        if slides_dir is not None:
            slides_dir.mkdir(parents=True, exist_ok=True)

        slides = []
        for index, page in enumerate(doc, start=1):
            image_path = None
            if slides_dir is not None:
                image_path = slides_dir / f"{index}.png"
                _render_page(page, image_path)
            slides.append(
                ExtractedSlide(slide=index, text=clean_text(page.get_text()), image_path=image_path)
            )

    return ExtractionResult(kind=SourceKind.SLIDES, slides=slides)


def _render_page(page: "pymupdf.Page", out_path: Path) -> None:
    width_pt = page.rect.width or 1
    zoom = min(TARGET_DPI / 72, MAX_IMAGE_WIDTH / width_pt)
    pixmap = page.get_pixmap(matrix=pymupdf.Matrix(zoom, zoom), alpha=False)
    pixmap.save(out_path)
