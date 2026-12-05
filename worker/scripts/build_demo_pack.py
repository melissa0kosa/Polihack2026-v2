"""Pre-process demo lectures into an offline demo pack (issue #23).

Reads ``demo/sources.json``, runs every lecture through the same pipeline as the worker API
(extraction -> notes -> flashcards and quiz) and writes contract-shaped JSON plus slide PNGs:

    demo/pack/manifest.json                    courses + lectures (contracts §2.1, §2.3)
    demo/pack/lectures/<id>/notes.json         like GET /v1/lectures/{id}/notes
    demo/pack/lectures/<id>/flashcards.json    like GET /v1/lectures/{id}/flashcards
    demo/pack/lectures/<id>/quiz.json          like GET /v1/lectures/{id}/quiz
    demo/pack/lectures/<id>/slides/<n>.png     like GET /v1/lectures/{id}/slides/{n}
    demo/pack/lectures/<id>/index.json         chat search index (#72), for load_demo_pack.py

IDs are stable (derived from the course key and file name), so re-running the script updates
the same lectures. Lectures whose source file is unchanged are skipped unless ``--force``; if
only their chat index is missing, just the index is built (extraction + free embeddings, no
notes or quiz generation).

Usage (from worker/, with worker/.env set up; the free profile costs nothing):

    .venv/Scripts/python scripts/build_demo_pack.py            # Windows
    .venv/bin/python scripts/build_demo_pack.py --force        # macOS/Linux, rebuild all
"""

from __future__ import annotations

import argparse
import hashlib
import json
import shutil
import sys
import tempfile
from datetime import UTC, datetime
from pathlib import Path
from uuid import UUID, uuid5

WORKER_DIR = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(WORKER_DIR))

from app.chat.embed import get_embedder  # noqa: E402
from app.chat.index import build_index  # noqa: E402
from app.config import CONTRACT_VERSION  # noqa: E402
from app.extract import ExtractionError, extract_file  # noqa: E402
from app.extract.models import SourceKind  # noqa: E402
from app.generate.cards import generate_cards  # noqa: E402
from app.generate.notes import generate_notes  # noqa: E402
from app.llm.errors import GenerationError  # noqa: E402

PACK_VERSION = 2  # 2: chat index per lecture
# Fixed namespace so demo IDs are the same on every machine.
DEMO_NAMESPACE = UUID("7c1f3a52-0d4e-4b8a-9f61-2e5d8c3b7a90")

MIME_TYPES = {
    ".pdf": "application/pdf",
    ".pptx": "application/vnd.openxmlformats-officedocument.presentationml.presentation",
    ".mp3": "audio/mpeg",
    ".m4a": "audio/mp4",
    ".ogg": "audio/ogg",
    ".wav": "audio/wav",
    ".mp4": "video/mp4",
}


def demo_id(*parts: str) -> UUID:
    return uuid5(DEMO_NAMESPACE, "/".join(parts))


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def write_json(path: Path, data) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    tmp.replace(path)


def load_manifest(path: Path) -> dict:
    if not path.is_file():
        return {}
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return {}


def build_lecture(
    source: Path,
    *,
    lecture_id: UUID,
    course_id: UUID,
    title: str,
    order_index: int,
    output_language: str,
    source_language: str | None,
    out_dir: Path,
) -> dict:
    """Process one lecture and write its files. Returns the Lecture row (contracts §2.3)."""
    mime = MIME_TYPES.get(source.suffix.lower())
    if mime is None:
        raise ValueError(f"unsupported file type: {source.name}")

    with tempfile.TemporaryDirectory(prefix="demo-pack-") as tmp:
        work = Path(tmp)
        extraction = extract_file(source, mime, work, language=source_language)
        notes = generate_notes(extraction, lecture_id, output_language)
        cards = generate_cards(extraction, notes.note, course_id)
        index = build_index(extraction, lecture_id, notes.suggested_title or title, get_embedder())

        lecture_dir = out_dir / "lectures" / str(lecture_id)
        if lecture_dir.exists():
            shutil.rmtree(lecture_dir)
        processed_at = datetime.now(UTC).isoformat().replace("+00:00", "Z")
        row = {
            "id": str(lecture_id),
            "course_id": str(course_id),
            "source_file_id": str(demo_id("file", str(lecture_id))),
            "title": title,
            "order_index": order_index,
            "status": "ready",
            "job_id": None,
            "error_code": None,
            "source_language": extraction.source_language or source_language,
            "output_language": output_language,
            "slide_count": extraction.slide_count,
            "duration_sec": (
                extraction.duration_sec if extraction.kind != SourceKind.SLIDES else None
            ),
            "estimated_minutes": extraction.estimated_minutes,
            "processed_at": processed_at,
            "suggested_title": notes.suggested_title or None,
        }
        lecture_info = {
            key: row[key]
            for key in (
                "id",
                "suggested_title",
                "source_language",
                "output_language",
                "slide_count",
                "duration_sec",
                "estimated_minutes",
            )
        }
        write_json(
            lecture_dir / "notes.json",
            {"lecture": lecture_info, "note": notes.note.model_dump(mode="json")},
        )
        write_json(
            lecture_dir / "flashcards.json",
            {
                "lecture_id": str(lecture_id),
                "flashcards": [c.model_dump(mode="json") for c in cards.flashcards],
            },
        )
        write_json(
            lecture_dir / "quiz.json",
            {
                "lecture_id": str(lecture_id),
                "questions": [q.model_dump(mode="json") for q in cards.questions],
            },
        )
        write_index(lecture_dir, index)
        slides = work / "slides"
        if slides.is_dir():
            shutil.copytree(slides, lecture_dir / "slides")
    return row


def add_index(
    source: Path, *, lecture_id: UUID, label: str, source_language: str | None, out_dir: Path
) -> None:
    """Build only the chat index of a lecture that is already in the pack."""
    with tempfile.TemporaryDirectory(prefix="demo-pack-") as tmp:
        extraction = extract_file(
            source, MIME_TYPES[source.suffix.lower()], Path(tmp), language=source_language
        )
    index = build_index(extraction, lecture_id, label, get_embedder())
    write_index(out_dir / "lectures" / str(lecture_id), index)


def write_index(lecture_dir: Path, index) -> None:
    data = index.model_dump(mode="json")
    if data.get("vectors"):  # 6 decimals is plenty for cosine ranking; keeps the pack small
        data["vectors"] = [[round(x, 6) for x in vector] for vector in data["vectors"]]
    write_json(lecture_dir / "index.json", data)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument(
        "--demo-dir",
        type=Path,
        default=WORKER_DIR.parent / "demo",
        help="folder with sources.json (default: ../demo)",
    )
    parser.add_argument("--force", action="store_true", help="rebuild unchanged lectures too")
    args = parser.parse_args(argv)

    demo_dir: Path = args.demo_dir.resolve()
    config = json.loads((demo_dir / "sources.json").read_text(encoding="utf-8"))
    out_dir = demo_dir / "pack"
    manifest_path = out_dir / "manifest.json"
    previous = load_manifest(manifest_path)
    previous_lectures = {lec["id"]: lec for lec in previous.get("lectures", [])}
    previous_hashes = previous.get("source_sha256", {})
    output_language = config.get("output_language", "en")

    courses, lectures, hashes, failures = [], [], {}, []
    for course in config["courses"]:
        course_id = demo_id("course", course["key"])
        courses.append(
            {
                "id": str(course_id),
                "name": course["name"],
                "code": course.get("code"),
                "source": course.get("source", "manual"),
                "folder_path": None,
                "moodle_site_url": None,
                "moodle_course_id": None,
                "color": course.get("color"),
            }
        )
        for lecture in course["lectures"]:
            source = (demo_dir / lecture["file"]).resolve()
            lecture_id = demo_id("lecture", course["key"], source.name)
            key = str(lecture_id)
            if not source.is_file():
                failures.append(f"{lecture['file']}: file not found")
                continue
            digest = sha256(source)
            hashes[key] = digest
            done = (out_dir / "lectures" / key / "quiz.json").is_file()
            if not args.force and done and previous_hashes.get(key) == digest:
                row = dict(previous_lectures[key], title=lecture["title"])
                row["order_index"] = lecture.get("order_index", row["order_index"])
                row["source_language"] = row["source_language"] or lecture.get("source_language")
                lectures.append(row)
                if (out_dir / "lectures" / key / "index.json").is_file():
                    print(f"= {source.name}: unchanged, skipped")
                    continue
                print(f"+ {source.name}: adding the chat index ...", flush=True)
                try:
                    add_index(
                        source,
                        lecture_id=lecture_id,
                        label=row.get("suggested_title") or row["title"],
                        source_language=row["source_language"],
                        out_dir=out_dir,
                    )
                except Exception as exc:  # the lecture stays in the pack, just without chat
                    failures.append(f"{source.name}: chat index: {type(exc).__name__}: {exc}")
                continue
            print(f"> {source.name}: processing ...", flush=True)
            try:
                row = build_lecture(
                    source,
                    lecture_id=lecture_id,
                    course_id=course_id,
                    title=lecture["title"],
                    order_index=lecture.get("order_index", 0),
                    output_language=lecture.get("output_language", output_language),
                    source_language=lecture.get("source_language"),
                    out_dir=out_dir,
                )
            except (ExtractionError, GenerationError, ValueError) as exc:
                failures.append(f"{source.name}: {exc}")
                failed = True
            except Exception as exc:  # network drops etc.: report, keep the rest of the pack
                failures.append(f"{source.name}: unexpected {type(exc).__name__}: {exc}")
                failed = True
            else:
                failed = False
            if failed:
                hashes.pop(key, None)
                if key in previous_lectures:  # keep the last good version
                    lectures.append(previous_lectures[key])
                    hashes[key] = previous_hashes.get(key, "")
                continue
            lectures.append(row)
            print(f"  ok: {row['suggested_title']!r}, {row['estimated_minutes']} min")

    write_json(
        manifest_path,
        {
            "pack_version": PACK_VERSION,
            "contract_version": CONTRACT_VERSION,
            "generated_at": datetime.now(UTC).isoformat().replace("+00:00", "Z"),
            "courses": courses,
            "lectures": lectures,
            "source_sha256": hashes,
        },
    )
    print(f"Wrote {manifest_path} ({len(courses)} courses, {len(lectures)} lectures)")
    for failure in failures:
        print(f"FAILED {failure}", file=sys.stderr)
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
