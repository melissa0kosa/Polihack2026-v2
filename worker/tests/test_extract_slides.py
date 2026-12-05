import subprocess
from pathlib import Path

import pymupdf
import pytest

from app.extract import (
    ExtractedSlide,
    ExtractionError,
    ExtractionErrorCode,
    ExtractionResult,
    SourceKind,
    extract_file,
)
from app.extract.pdf import MAX_IMAGE_WIDTH
from app.extract.text import clean_text
from tests.conftest import make_pdf, make_pptx

PDF = "application/pdf"
PPTX = "application/vnd.openxmlformats-officedocument.presentationml.presentation"


def test_pdf_text_and_images_per_page(tmp_path: Path, work_dir: Path):
    pdf = make_pdf(tmp_path / "l.pdf", ["Heaps and priority queues", "A heap is a complete tree"])

    result = extract_file(pdf, PDF, work_dir)

    assert result.kind == SourceKind.SLIDES
    assert [s.slide for s in result.slides] == [1, 2]
    assert "Heaps and priority queues" in result.slides[0].text
    assert "complete tree" in result.slides[1].text
    for slide in result.slides:
        assert slide.image_path == work_dir / "slides" / f"{slide.slide}.png"
        assert slide.image_path.exists()
        pix = pymupdf.Pixmap(str(slide.image_path))
        assert 0 < pix.width <= MAX_IMAGE_WIDTH
    assert result.slide_count == 2
    assert result.duration_sec is None
    assert result.estimated_minutes == 15  # minimum


def test_pdf_page_without_text_is_kept(tmp_path: Path, work_dir: Path):
    pdf = make_pdf(tmp_path / "l.pdf", ["Intro", ""])
    result = extract_file(pdf, PDF, work_dir)
    assert [s.text for s in result.slides] == ["Intro", ""]


def test_scanned_pdf_without_text_keeps_images(tmp_path: Path, work_dir: Path):
    pdf = make_pdf(tmp_path / "scan.pdf", ["", ""])
    result = extract_file(pdf, PDF, work_dir)
    assert [s.text for s in result.slides] == ["", ""]
    assert all(s.image_path and s.image_path.exists() for s in result.slides)


def test_slides_without_text_or_images_count_as_empty():
    result = ExtractionResult(kind=SourceKind.SLIDES, slides=[ExtractedSlide(slide=1)])
    assert result.is_empty


def test_password_protected_pdf_fails(tmp_path: Path, work_dir: Path):
    pdf = make_pdf(tmp_path / "locked.pdf", ["secret"], password="pw")
    with pytest.raises(ExtractionError) as err:
        extract_file(pdf, PDF, work_dir)
    assert err.value.code == ExtractionErrorCode.EXTRACTION_FAILED
    assert "password" in err.value.message


def test_corrupt_pdf_fails(tmp_path: Path, work_dir: Path):
    bad = tmp_path / "bad.pdf"
    bad.write_bytes(b"this is not a pdf at all")
    with pytest.raises(ExtractionError) as err:
        extract_file(bad, PDF, work_dir)
    assert err.value.code == ExtractionErrorCode.EXTRACTION_FAILED


def test_empty_file_fails(tmp_path: Path, work_dir: Path):
    empty = tmp_path / "empty.pdf"
    empty.write_bytes(b"")
    with pytest.raises(ExtractionError) as err:
        extract_file(empty, PDF, work_dir)
    assert err.value.code == ExtractionErrorCode.EXTRACTION_FAILED


def test_unsupported_type(tmp_path: Path, work_dir: Path):
    doc = tmp_path / "notes.docx"
    doc.write_bytes(b"x")
    with pytest.raises(ExtractionError) as err:
        extract_file(doc, "application/msword", work_dir)
    assert err.value.code == ExtractionErrorCode.UNSUPPORTED_FILE_TYPE


def test_mime_type_parameters_are_ignored(tmp_path: Path, work_dir: Path):
    pdf = make_pdf(tmp_path / "l.pdf", ["Intro"])
    assert extract_file(pdf, "Application/PDF; charset=binary", work_dir).slide_count == 1


def test_delete_source_removes_upload(tmp_path: Path, work_dir: Path):
    pdf = make_pdf(tmp_path / "l.pdf", ["Intro"])
    extract_file(pdf, PDF, work_dir, delete_source=True)
    assert not pdf.exists()


def test_pptx_text_notes_and_tables(tmp_path: Path, work_dir: Path, monkeypatch):
    monkeypatch.setattr("app.extract.pptx.shutil.which", lambda _name: None)  # no LibreOffice
    pptx = make_pptx(
        tmp_path / "l.pptx",
        [
            ("Heaps", "Complete binary tree\nHeap property", "Say this is on the exam"),
            ("Insert", "Add at the end, sift up", ""),
        ],
    )

    result = extract_file(pptx, PPTX, work_dir)

    assert result.slide_count == 3
    first = result.slides[0]
    assert "Heaps" in first.text and "Heap property" in first.text
    assert first.speaker_notes == "Say this is on the exam"
    assert result.slides[1].speaker_notes == ""
    assert "insert | O(log n)" in result.slides[2].text
    assert all(s.image_path is None for s in result.slides)  # text-only without LibreOffice


def test_pptx_images_via_libreoffice(tmp_path: Path, work_dir: Path, monkeypatch):
    """LibreOffice is faked: it 'converts' the deck by writing a 3-page PDF."""
    pptx = make_pptx(tmp_path / "deck.pptx", [("A", "a", ""), ("B", "b", "")])
    monkeypatch.setattr("app.extract.pptx.shutil.which", lambda name: f"/usr/bin/{name}")

    def fake_run(cmd, **_kwargs):
        outdir = Path(cmd[cmd.index("--outdir") + 1])
        make_pdf(outdir / "deck.pdf", ["A", "B", "Complexity"])

    monkeypatch.setattr("app.extract.pptx.subprocess.run", fake_run)

    result = extract_file(pptx, PPTX, work_dir)

    assert [s.image_path for s in result.slides] == [
        work_dir / "slides" / f"{n}.png" for n in (1, 2, 3)
    ]
    assert all(s.image_path.exists() for s in result.slides)


def test_pptx_libreoffice_failure_falls_back_to_text(tmp_path: Path, work_dir: Path, monkeypatch):
    pptx = make_pptx(tmp_path / "deck.pptx", [("A", "a", "")])
    monkeypatch.setattr("app.extract.pptx.shutil.which", lambda name: f"/usr/bin/{name}")

    def failing_run(cmd, **_kwargs):
        raise subprocess.TimeoutExpired(cmd, 1)

    monkeypatch.setattr("app.extract.pptx.subprocess.run", failing_run)

    result = extract_file(pptx, PPTX, work_dir)
    assert result.slides[0].text and result.slides[0].image_path is None


def test_corrupt_pptx_fails(tmp_path: Path, work_dir: Path):
    bad = tmp_path / "bad.pptx"
    bad.write_bytes(b"PK not really a zip")
    with pytest.raises(ExtractionError) as err:
        extract_file(bad, PPTX, work_dir)
    assert err.value.code == ExtractionErrorCode.EXTRACTION_FAILED


def test_clean_text_normalizes_whitespace():
    assert clean_text("  a \t b\r\n\r\n\r\n\nc  d  ") == "a b\n\nc d"
