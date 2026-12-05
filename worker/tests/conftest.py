"""Builds small sample lecture files at test time, so no binary fixtures live in git."""

import math
import struct
import wave
from pathlib import Path

import pymupdf
import pytest
from pptx import Presentation
from pptx.util import Inches


def make_pdf(path: Path, pages: list[str], password: str | None = None) -> Path:
    doc = pymupdf.open()
    for text in pages:
        page = doc.new_page()
        if text:
            page.insert_text((72, 72), text, fontsize=14)
    if password:
        doc.save(path, encryption=pymupdf.PDF_ENCRYPT_AES_256, user_pw=password, owner_pw=password)
    else:
        doc.save(path)
    doc.close()
    return path


def make_pptx(path: Path, slides: list[tuple[str, str, str]]) -> Path:
    """slides: (title, body, speaker notes)"""
    prs = Presentation()
    layout = prs.slide_layouts[1]  # title and content
    for title, body, notes in slides:
        slide = prs.slides.add_slide(layout)
        slide.shapes.title.text = title
        slide.placeholders[1].text = body
        if notes:
            slide.notes_slide.notes_text_frame.text = notes
    # One extra slide with a table, to check table text is read.
    slide = prs.slides.add_slide(prs.slide_layouts[5])
    slide.shapes.title.text = "Complexity"
    table = slide.shapes.add_table(2, 2, Inches(1), Inches(2), Inches(6), Inches(1)).table
    table.cell(0, 0).text, table.cell(0, 1).text = "insert", "O(log n)"
    table.cell(1, 0).text, table.cell(1, 1).text = "peek", "O(1)"
    prs.save(path)
    return path


def make_wav(path: Path, seconds: float, silent: bool = False) -> Path:
    rate = 16000
    frames = bytearray()
    for i in range(int(seconds * rate)):
        value = 0 if silent else int(8000 * math.sin(2 * math.pi * 440 * i / rate))
        frames += struct.pack("<h", value)
    with wave.open(str(path), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(rate)
        w.writeframes(bytes(frames))
    return path


@pytest.fixture
def work_dir(tmp_path: Path) -> Path:
    return tmp_path / "lecture"


@pytest.fixture(autouse=True)
def llm_test_env(monkeypatch):
    """No network, no response cache, and one Claude model on every tier (no escalation).

    Tests for routing/escalation override the tier models themselves.
    """
    from app import llm
    from app.chat.embed import set_embedder
    from app.config import settings
    from app.llm.pricing import ledger

    monkeypatch.setattr(settings, "llm_profile", "claude")
    monkeypatch.setattr(settings, "force_tier", "")
    monkeypatch.setattr(settings, "llm_cache", False)
    for tier in ("fast", "standard", "premium"):
        monkeypatch.setattr(settings, f"claude_{tier}_model", "claude-opus-5-5")
    ledger.entries.clear()
    set_embedder(None)  # keyword-only search unless a test installs a fake embedder
    yield
    llm.set_providers(None)
    set_embedder(None)
    ledger.entries.clear()


@pytest.fixture(autouse=True)
def _model_passes_off(monkeypatch):
    """Tests never depend on a developer's worker/.env: the optional model verification and
    review passes start off, as in the defaults (#112). Tests of those passes use
    `model_passes`."""
    from app.config import settings

    monkeypatch.setattr(settings, "verify_notes", False)
    monkeypatch.setattr(settings, "review_questions", False)
    # One cards call, so queued fake replies stay in order; #189 tests turn it on.
    monkeypatch.setattr(settings, "parallel_cards", False)


@pytest.fixture
def model_passes(monkeypatch):
    from app.config import settings

    monkeypatch.setattr(settings, "verify_notes", True)
    monkeypatch.setattr(settings, "review_questions", True)
