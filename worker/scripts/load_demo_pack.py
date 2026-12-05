"""Load the demo pack into the worker's store for one user (issue #23).

After this, the running worker serves the pre-processed demo lectures to that user exactly
like lectures it processed itself: notes, flashcards, quiz, slide images and chat
(POST /v1/courses/{course_id}/chat). Nothing is generated, so it needs no model quota.

The user id is the Supabase user the demo signs in as (Supabase dashboard -> Authentication
-> Users, or the `sub` of the app's access token). Running it again replaces that user's
demo lectures with the current pack.

Usage (from worker/, with worker/.env set up so DATA_DIR matches the running worker):

    .venv/Scripts/python scripts/load_demo_pack.py --user <uuid>     # Windows
    .venv/bin/python scripts/load_demo_pack.py --user <uuid>         # macOS/Linux
"""

from __future__ import annotations

import argparse
import json
import shutil
import sys
import tempfile
from datetime import datetime
from pathlib import Path
from uuid import UUID, uuid5

WORKER_DIR = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(WORKER_DIR))

from app.chat.index import INDEX_VERSION, LectureIndex  # noqa: E402
from app.models import Flashcard, Note, QuizQuestion  # noqa: E402
from app.store import JobStatus, LectureRecord, get_store  # noqa: E402

JOB_NAMESPACE = UUID("2b9d4e61-7a3c-4f08-b5e2-9c1d0a6f8e47")


def read(path: Path):
    return json.loads(path.read_text(encoding="utf-8"))


def load_lecture(store, user_id: UUID, row: dict, folder: Path) -> list[str]:
    """Store one pack lecture for `user_id`. Returns warnings (missing optional parts)."""
    warnings = []
    lecture_id = UUID(row["id"])
    processed_at = row.get("processed_at")
    record = LectureRecord(
        id=lecture_id,
        user_id=user_id,
        course_id=UUID(row["course_id"]),
        title=row["title"],
        order_index=row.get("order_index", 0),
        output_language=row.get("output_language") or "en",
        requested_source_language=row.get("source_language") or "auto",
        # Stable per user and lecture, so re-loading replaces the same lecture.
        job_id=uuid5(JOB_NAMESPACE, f"{user_id}/{lecture_id}"),
        status=JobStatus.PROCESSING,
    )
    store.start_lecture(record)

    note = Note.model_validate(read(folder / "notes.json")["note"])
    flashcards = [
        Flashcard.model_validate(c) for c in read(folder / "flashcards.json")["flashcards"]
    ]
    questions = [QuizQuestion.model_validate(q) for q in read(folder / "quiz.json")["questions"]]

    index = None
    if (folder / "index.json").is_file():
        index = LectureIndex.model_validate(read(folder / "index.json"))
        if index.version != INDEX_VERSION or index.lecture_id != lecture_id:
            warnings.append("chat index is outdated: rebuild the pack")
            index = None
    else:
        warnings.append("no chat index: run build_demo_pack.py first")

    record.status = JobStatus.READY
    record.suggested_title = row.get("suggested_title")
    record.source_language = row.get("source_language")
    record.slide_count = row.get("slide_count")
    record.duration_sec = row.get("duration_sec")
    record.estimated_minutes = row.get("estimated_minutes")
    record.processed_at = (
        datetime.fromisoformat(processed_at.replace("Z", "+00:00")) if processed_at else None
    )
    with tempfile.TemporaryDirectory(prefix="demo-load-") as tmp:
        slides = None
        if (folder / "slides").is_dir():  # save_results moves the folder: give it a copy
            slides = Path(tmp) / "slides"
            shutil.copytree(folder / "slides", slides)
        store.save_results(record, note, flashcards, questions, slides_src=slides, index=index)
    return warnings


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--user", required=True, type=UUID, help="Supabase user id (uuid)")
    parser.add_argument(
        "--demo-dir",
        type=Path,
        default=WORKER_DIR.parent / "demo",
        help="folder with pack/manifest.json (default: ../demo)",
    )
    args = parser.parse_args(argv)

    pack = args.demo_dir.resolve() / "pack"
    if not (pack / "manifest.json").is_file():
        print(f"No demo pack at {pack}: run build_demo_pack.py first.", file=sys.stderr)
        return 1
    manifest = read(pack / "manifest.json")
    store = get_store()
    problems = 0
    for row in manifest["lectures"]:
        folder = pack / "lectures" / row["id"]
        try:
            warnings = load_lecture(store, args.user, row, folder)
        except (OSError, ValueError, KeyError) as exc:
            problems += 1
            print(f"FAILED {row['title']}: {type(exc).__name__}: {exc}", file=sys.stderr)
            continue
        status = "ok" if not warnings else "ok, " + "; ".join(warnings)
        problems += bool(warnings)
        print(f"{row['title']}: {status}")
    print(f"Loaded {len(manifest['lectures'])} lectures for user {args.user} into {store.root}")
    return 1 if problems else 0


if __name__ == "__main__":
    raise SystemExit(main())
