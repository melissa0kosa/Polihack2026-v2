"""The demo pack builder (scripts/build_demo_pack.py) and the committed pack in demo/pack."""

import importlib.util
import json
import shutil
from pathlib import Path
from uuid import UUID

import pytest

from app.chat.index import INDEX_VERSION, LectureIndex
from app.llm.errors import GenerationError
from app.models import Flashcard, Note, QuizQuestion

REPO = Path(__file__).resolve().parents[2]
PACK = REPO / "demo" / "pack"


def load_script():
    spec = importlib.util.spec_from_file_location(
        "build_demo_pack", REPO / "worker" / "scripts" / "build_demo_pack.py"
    )
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


build = load_script()


# --- the committed pack ------------------------------------------------------------------


def read(path: Path):
    return json.loads(path.read_text(encoding="utf-8"))


@pytest.mark.skipif(not (PACK / "manifest.json").is_file(), reason="no demo pack committed")
def test_committed_pack_matches_the_contract():
    manifest = read(PACK / "manifest.json")
    course_ids = {c["id"] for c in manifest["courses"]}
    assert manifest["lectures"], "pack has no lectures"
    for lecture in manifest["lectures"]:
        assert lecture["course_id"] in course_ids
        assert lecture["status"] == "ready"
        assert lecture["estimated_minutes"] >= 15
        lecture_id = UUID(lecture["id"])
        folder = PACK / "lectures" / lecture["id"]

        notes = read(folder / "notes.json")
        assert notes["lecture"]["id"] == lecture["id"]
        note = Note.model_validate(notes["note"])
        assert note.lecture_id == lecture_id

        cards = [
            Flashcard.model_validate(c) for c in read(folder / "flashcards.json")["flashcards"]
        ]
        questions = [
            QuizQuestion.model_validate(q) for q in read(folder / "quiz.json")["questions"]
        ]
        assert len(cards) >= 5 and len(questions) >= 3
        assert all(c.lecture_id == lecture_id for c in cards)

        # Every slide citation points at a slide the pack can show (when it has images).
        slides = folder / "slides"
        if lecture["slide_count"] and slides.is_dir():
            for section in note.content.sections:
                for bullet in section.bullets:
                    for citation in bullet.citations:
                        if citation.slide is not None:
                            assert (slides / f"{citation.slide}.png").is_file()

        # Chat index (#72): every lecture has one, with embeddings for every chunk.
        index = LectureIndex.model_validate(read(folder / "index.json"))
        assert index.lecture_id == lecture_id and index.version == INDEX_VERSION
        assert index.chunks and index.has_vectors
        assert all(c.lecture_id == lecture_id for c in index.chunks)


# --- the builder ---------------------------------------------------------------------------


def test_ids_are_stable_and_distinct():
    assert build.demo_id("lecture", "ads", "a.pdf") == build.demo_id("lecture", "ads", "a.pdf")
    assert build.demo_id("lecture", "ads", "a.pdf") != build.demo_id("lecture", "os", "a.pdf")


@pytest.fixture
def demo_dir(tmp_path):
    (tmp_path / "sources").mkdir()
    (tmp_path / "sources" / "one.pdf").write_bytes(b"%PDF one")
    (tmp_path / "sources" / "two.pdf").write_bytes(b"%PDF two")
    config = {
        "output_language": "en",
        "courses": [
            {
                "key": "c",
                "name": "Course",
                "lectures": [
                    {"file": "sources/one.pdf", "title": "One", "order_index": 0},
                    {"file": "sources/two.pdf", "title": "Two", "order_index": 1},
                    {"file": "sources/missing.pdf", "title": "Gone"},
                ],
            }
        ],
    }
    (tmp_path / "sources.json").write_text(json.dumps(config), encoding="utf-8")
    return tmp_path


def fake_build(calls, fail=()):
    def build_lecture(source, *, lecture_id, course_id, title, out_dir, **kwargs):
        calls.append(source.name)
        if source.name in fail:
            raise GenerationError("Gemini server error (503).")
        folder = out_dir / "lectures" / str(lecture_id)
        folder.mkdir(parents=True, exist_ok=True)
        (folder / "quiz.json").write_text("{}", encoding="utf-8")
        (folder / "index.json").write_text("{}", encoding="utf-8")
        return {
            "id": str(lecture_id),
            "course_id": str(course_id),
            "title": title,
            "order_index": kwargs["order_index"],
            "source_language": None,
            "status": "ready",
            "suggested_title": title,
            "estimated_minutes": 15,
        }

    return build_lecture


def test_builder_skips_unchanged_and_keeps_last_good_version(demo_dir, monkeypatch):
    calls = []
    monkeypatch.setattr(build, "build_lecture", fake_build(calls))
    assert build.main(["--demo-dir", str(demo_dir)]) == 1  # missing.pdf is reported
    assert calls == ["one.pdf", "two.pdf"]
    manifest = read(demo_dir / "pack" / "manifest.json")
    assert [lec["title"] for lec in manifest["lectures"]] == ["One", "Two"]

    # Second run: nothing changed, nothing is processed.
    calls.clear()
    build.main(["--demo-dir", str(demo_dir)])
    assert calls == []

    # two.pdf changes and its rebuild fails: the previous version stays in the pack.
    (demo_dir / "sources" / "two.pdf").write_bytes(b"%PDF two v2")
    monkeypatch.setattr(build, "build_lecture", fake_build(calls, fail={"two.pdf"}))
    assert build.main(["--demo-dir", str(demo_dir)]) == 1
    assert calls == ["two.pdf"]
    manifest = read(demo_dir / "pack" / "manifest.json")
    assert [lec["title"] for lec in manifest["lectures"]] == ["One", "Two"]

    # --force rebuilds everything.
    calls.clear()
    monkeypatch.setattr(build, "build_lecture", fake_build(calls))
    build.main(["--demo-dir", str(demo_dir), "--force"])
    assert calls == ["one.pdf", "two.pdf"]


def test_unexpected_errors_do_not_abort_the_pack(demo_dir, monkeypatch):
    calls = []

    def flaky(source, **kwargs):
        if source.name == "one.pdf":
            raise ConnectionError("Server disconnected")
        return fake_build(calls)(source, **kwargs)

    monkeypatch.setattr(build, "build_lecture", flaky)
    assert build.main(["--demo-dir", str(demo_dir)]) == 1
    manifest = read(demo_dir / "pack" / "manifest.json")
    assert [lec["title"] for lec in manifest["lectures"]] == ["Two"]


def test_real_build_with_fake_model(demo_dir, monkeypatch, tmp_path):
    """build_lecture writes contract files and slide images (LLM replaced by fakes)."""
    from tests.conftest import make_pdf

    pdf = make_pdf(tmp_path / "real.pdf", ["Heaps", "Insert is O(log n)"])

    class Notes:
        suggested_title = "Heaps"

        def __init__(self, lecture_id):
            self.note = Note.model_validate(
                {
                    "id": "1f2e3d4c-5b6a-4978-8695-a4b3c2d1e0f9",
                    "lecture_id": str(lecture_id),
                    "language": "en",
                    "verified": True,
                    "model": "fake",
                    "generated_at": "2026-12-05T10:00:00Z",
                    "content": {
                        "summary": {"text": "Heaps.", "citations": []},
                        "sections": [],
                        "key_concepts": [],
                        "glossary": [],
                        "exam_topics": [],
                    },
                }
            )

    class Cards:
        flashcards = []
        questions = []

    monkeypatch.setattr(build, "generate_notes", lambda ex, lid, lang: Notes(lid))
    monkeypatch.setattr(build, "generate_cards", lambda ex, note, cid: Cards())
    out = tmp_path / "pack"
    lecture_id = build.demo_id("lecture", "x", "real.pdf")
    row = build.build_lecture(
        pdf,
        lecture_id=lecture_id,
        course_id=build.demo_id("course", "x"),
        title="real.pdf",
        order_index=0,
        output_language="en",
        source_language="en",
        out_dir=out,
    )
    folder = out / "lectures" / str(lecture_id)
    assert row["slide_count"] == 2 and row["source_language"] == "en"
    assert row["suggested_title"] == "Heaps"
    assert read(folder / "notes.json")["lecture"]["slide_count"] == 2
    assert sorted(p.name for p in (folder / "slides").iterdir()) == ["1.png", "2.png"]
    assert read(folder / "quiz.json") == {"lecture_id": str(lecture_id), "questions": []}
    shutil.rmtree(out)


def test_lectures_missing_only_their_index_get_just_the_index(demo_dir, monkeypatch):
    calls, indexed = [], []
    monkeypatch.setattr(build, "build_lecture", fake_build(calls))
    build.main(["--demo-dir", str(demo_dir)])
    (
        demo_dir
        / "pack"
        / "lectures"
        / str(build.demo_id("lecture", "c", "two.pdf"))
        / "index.json"
    ).unlink()

    def add_index(source, *, lecture_id, label, source_language, out_dir):
        indexed.append((source.name, label))
        if source.name == "two.pdf":
            raise ConnectionError("embeddings down")

    monkeypatch.setattr(build, "add_index", add_index)
    calls.clear()
    assert build.main(["--demo-dir", str(demo_dir)]) == 1  # the failure is reported ...
    assert calls == [] and indexed == [("two.pdf", "Two")]  # ... no notes/quiz regenerated
    manifest = read(demo_dir / "pack" / "manifest.json")
    assert [lec["title"] for lec in manifest["lectures"]] == ["One", "Two"]  # ... both kept
