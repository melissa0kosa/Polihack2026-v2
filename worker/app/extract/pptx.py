import logging
import shutil
import subprocess
import tempfile
from pathlib import Path

from pptx import Presentation
from pptx.enum.shapes import MSO_SHAPE_TYPE
from pptx.exc import PackageNotFoundError

from app.extract.models import (
    ExtractedSlide,
    ExtractionError,
    ExtractionErrorCode,
    ExtractionResult,
    SourceKind,
)
from app.extract.pdf import extract_pdf
from app.extract.text import clean_text

log = logging.getLogger(__name__)

LIBREOFFICE_TIMEOUT_SEC = 180


def extract_pptx(path: Path, slides_dir: Path | None) -> ExtractionResult:
    """Slide text and speaker notes via python-pptx.

    Slide images need LibreOffice (`soffice`) to render the deck to PDF. Without it the
    slides are text-only, which is enough for notes and cards.
    """
    try:
        presentation = Presentation(str(path))
    except (PackageNotFoundError, KeyError, ValueError, OSError) as exc:
        log.info("Could not open PPTX: %s", exc)  # detail (with server paths) stays in the log
        raise ExtractionError(
            ExtractionErrorCode.EXTRACTION_FAILED,
            "The file could not be opened as a PowerPoint (.pptx). It may be corrupt.",
        ) from None

    slides = []
    for index, slide in enumerate(presentation.slides, start=1):
        notes = ""
        if slide.has_notes_slide and slide.notes_slide.notes_text_frame is not None:
            notes = slide.notes_slide.notes_text_frame.text
        slides.append(
            ExtractedSlide(slide=index, text=_slide_text(slide), speaker_notes=clean_text(notes))
        )

    if not slides:
        raise ExtractionError(ExtractionErrorCode.EXTRACTION_FAILED, "The presentation is empty.")

    if slides_dir is not None:
        _attach_images(path, slides, slides_dir)

    return ExtractionResult(kind=SourceKind.SLIDES, slides=slides)


def _slide_text(slide) -> str:
    parts: list[str] = []
    for shape in slide.shapes:
        parts.extend(_shape_text(shape))
    return clean_text("\n".join(parts))


def _shape_text(shape) -> list[str]:
    if shape.shape_type == MSO_SHAPE_TYPE.GROUP:
        return [text for child in shape.shapes for text in _shape_text(child)]
    if getattr(shape, "has_table", False) and shape.has_table:
        return [" | ".join(cell.text for cell in row.cells) for row in shape.table.rows]
    if getattr(shape, "has_text_frame", False) and shape.has_text_frame:
        return [shape.text_frame.text]
    return []


def _attach_images(path: Path, slides: list[ExtractedSlide], slides_dir: Path) -> None:
    soffice = shutil.which("soffice") or shutil.which("libreoffice")
    if soffice is None:
        log.info("LibreOffice not found; PPTX slides will have no images")
        return

    with tempfile.TemporaryDirectory() as tmp:
        try:
            subprocess.run(
                [soffice, "--headless", "--convert-to", "pdf", "--outdir", tmp, str(path)],
                check=True,
                capture_output=True,
                timeout=LIBREOFFICE_TIMEOUT_SEC,
            )
        except (subprocess.SubprocessError, OSError) as exc:
            log.warning("LibreOffice conversion failed, continuing without images: %s", exc)
            return

        pdf_path = Path(tmp) / f"{path.stem}.pdf"
        if not pdf_path.exists():
            log.warning("LibreOffice produced no PDF, continuing without images")
            return
        try:
            rendered = extract_pdf(pdf_path, slides_dir)
        except ExtractionError as exc:
            log.warning("Could not render converted PDF, continuing without images: %s", exc)
            return

    images = {s.slide: s.image_path for s in rendered.slides}
    for slide in slides:
        slide.image_path = images.get(slide.slide)
