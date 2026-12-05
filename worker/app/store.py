"""Worker-side storage: lecture records, results, slide images and job records on disk.

    {data_dir}/users/{user_id}/lectures/{lecture_id}/
        lecture.json      worker-owned lecture metadata + status
        notes.json        Note (contract 2.5)
        flashcards.json   [Flashcard]
        quiz.json         [QuizQuestion]
        index.json        LectureIndex: text chunks + embeddings for chat search (#72)
        slides/{n}.png    slide images for citation previews
    {data_dir}/jobs/{job_id}.json

Everything is scoped by user id, so one user can never read another user's lecture.
Writes are atomic (temp file + rename).
"""

import json
import os
import shutil
import tempfile
import threading
import time
from datetime import datetime
from enum import StrEnum
from pathlib import Path
from typing import TYPE_CHECKING
from uuid import UUID

from pydantic import BaseModel

from app.config import settings
from app.models import Flashcard, Note, QuizQuestion

if TYPE_CHECKING:
    from app.chat.index import LectureIndex
    from app.graph import LectureGraph


class JobStatus(StrEnum):
    QUEUED = "queued"
    PROCESSING = "processing"
    READY = "ready"
    FAILED = "failed"
    DUPLICATE = "duplicate"  # same content as another lecture (#140)


class Stage(StrEnum):
    QUEUED = "queued"
    EXTRACTING = "extracting"
    TRANSCRIBING = "transcribing"
    GENERATING_NOTES = "generating_notes"
    GENERATING_CARDS = "generating_cards"
    SAVING = "saving"
    DONE = "done"


class JobError(BaseModel):
    code: str
    message: str
    retry_at: datetime | None = None  # only for quota_exceeded (contracts 3.6, #128)


class Job(BaseModel):
    job_id: UUID
    lecture_id: UUID
    user_id: UUID
    status: JobStatus = JobStatus.QUEUED
    stage: Stage = Stage.QUEUED
    progress: float = 0.0
    error: JobError | None = None
    duplicate_of: UUID | None = None  # set with status duplicate (#140)
    created_at: datetime
    updated_at: datetime


class LectureRecord(BaseModel):
    """What the worker knows about a lecture (upload metadata + worker-owned columns)."""

    id: UUID
    user_id: UUID
    course_id: UUID
    title: str
    order_index: int
    output_language: str
    requested_source_language: str
    job_id: UUID
    status: JobStatus
    error_code: str | None = None
    suggested_title: str | None = None
    source_language: str | None = None
    slide_count: int | None = None
    duration_sec: float | None = None
    estimated_minutes: int | None = None
    processed_at: datetime | None = None
    duplicate_of: UUID | None = None
    # The course's ready lectures to compare with before any AI call (#140).
    compare_lecture_ids: list[UUID] = []


class Store:
    def __init__(self, root: Path):
        self.root = root
        self._lock = threading.Lock()

    # --- paths ---------------------------------------------------------------------------

    def lecture_dir(self, user_id: UUID, lecture_id: UUID) -> Path:
        return self.root / "users" / str(user_id) / "lectures" / str(lecture_id)

    def slides_dir(self, user_id: UUID, lecture_id: UUID) -> Path:
        return self.lecture_dir(user_id, lecture_id) / "slides"

    def work_dir(self, job_id: UUID) -> Path:
        """Per-job scratch folder (extraction output). Removed when the job ends."""
        return self.root / "work" / str(job_id)

    def uploads_dir(self) -> Path:
        path = self.root / "uploads"
        path.mkdir(parents=True, exist_ok=True)
        return path

    # --- jobs ----------------------------------------------------------------------------

    def save_job(self, job: Job) -> None:
        _write_json(self.root / "jobs" / f"{job.job_id}.json", job.model_dump(mode="json"))

    def get_job(self, job_id: UUID) -> Job | None:
        data = _read_json(self.root / "jobs" / f"{job_id}.json")
        return Job.model_validate(data) if data is not None else None

    def unfinished_jobs(self) -> list[Job]:
        jobs_dir = self.root / "jobs"
        if not jobs_dir.exists():
            return []
        jobs = []
        for path in jobs_dir.glob("*.json"):
            data = _read_json(path)
            if data is None:
                continue
            job = Job.model_validate(data)
            if job.status in (JobStatus.QUEUED, JobStatus.PROCESSING):
                jobs.append(job)
        return jobs

    # --- lectures ------------------------------------------------------------------------

    def save_lecture(self, record: LectureRecord) -> None:
        _write_json(
            self.lecture_dir(record.user_id, record.id) / "lecture.json",
            record.model_dump(mode="json"),
        )

    def get_lecture(self, user_id: UUID, lecture_id: UUID) -> LectureRecord | None:
        data = _read_json(self.lecture_dir(user_id, lecture_id) / "lecture.json")
        return LectureRecord.model_validate(data) if data is not None else None

    def start_lecture(self, record: LectureRecord) -> None:
        """New upload for this lecture: drop previous results and slide images."""
        with self._lock:
            directory = self.lecture_dir(record.user_id, record.id)
            for name in (
                "notes.json",
                "flashcards.json",
                "quiz.json",
                "index.json",
                "text.json",
                "graph.json",
            ):
                (directory / name).unlink(missing_ok=True)
            shutil.rmtree(directory / "slides", ignore_errors=True)
            self.save_lecture(record)

    def save_results(
        self,
        record: LectureRecord,
        note: Note,
        flashcards: list[Flashcard],
        questions: list[QuizQuestion],
        slides_src: Path | None = None,
        index: "LectureIndex | None" = None,
        text: list[str] | None = None,
        graph: "LectureGraph | None" = None,
    ) -> bool:
        """Store results unless a newer upload replaced this job. Returns False if stale.

        `slides_src`: the job's extracted slide images; they replace the lecture's slides.
        `index`: the lecture's chat search index (#72).
        `text`: the texts compared for duplicates (#140), see `app.dedupe.units`.
        `graph`: the lecture's concept links and concept vectors (#173).
        """
        with self._lock:
            current = self.get_lecture(record.user_id, record.id)
            if current is None or current.job_id != record.job_id:
                return False
            directory = self.lecture_dir(record.user_id, record.id)
            shutil.rmtree(directory / "slides", ignore_errors=True)
            if slides_src is not None and slides_src.is_dir():
                directory.mkdir(parents=True, exist_ok=True)
                shutil.move(str(slides_src), str(directory / "slides"))
            _write_json(directory / "notes.json", note.model_dump(mode="json"))
            _write_json(
                directory / "flashcards.json", [c.model_dump(mode="json") for c in flashcards]
            )
            _write_json(directory / "quiz.json", [q.model_dump(mode="json") for q in questions])
            if index is not None:
                _write_json(directory / "index.json", index.model_dump(mode="json"))
            else:
                (directory / "index.json").unlink(missing_ok=True)
            if text is not None:
                _write_json(directory / "text.json", text)
            if graph is not None:
                _write_json(directory / "graph.json", graph.model_dump(mode="json"))
            else:
                (directory / "graph.json").unlink(missing_ok=True)
            self.save_lecture(record)
            return True

    def get_text(self, user_id: UUID, lecture_id: UUID) -> list[str] | None:
        """Texts to compare for duplicates (#140). Lectures processed before #140 have none
        saved; their chat index chunks stand in (one per slide, or transcript windows)."""
        directory = self.lecture_dir(user_id, lecture_id)
        data = _read_json(directory / "text.json")
        if data is not None:
            return list(data)
        index = self.get_index(user_id, lecture_id)
        return [c.text for c in index.chunks] if index is not None else None

    def update_lecture_if_current(self, record: LectureRecord) -> bool:
        with self._lock:
            current = self.get_lecture(record.user_id, record.id)
            if current is None or current.job_id != record.job_id:
                return False
            self.save_lecture(record)
            return True

    def get_note(self, user_id: UUID, lecture_id: UUID) -> Note | None:
        data = _read_json(self.lecture_dir(user_id, lecture_id) / "notes.json")
        return Note.model_validate(data) if data is not None else None

    def get_flashcards(self, user_id: UUID, lecture_id: UUID) -> list[Flashcard] | None:
        data = _read_json(self.lecture_dir(user_id, lecture_id) / "flashcards.json")
        return [Flashcard.model_validate(c) for c in data] if data is not None else None

    def get_quiz(self, user_id: UUID, lecture_id: UUID) -> list[QuizQuestion] | None:
        data = _read_json(self.lecture_dir(user_id, lecture_id) / "quiz.json")
        return [QuizQuestion.model_validate(q) for q in data] if data is not None else None

    def get_index(self, user_id: UUID, lecture_id: UUID) -> "LectureIndex | None":
        from app.chat.index import INDEX_VERSION, LectureIndex

        data = _read_json(self.lecture_dir(user_id, lecture_id) / "index.json")
        if data is None or data.get("version") != INDEX_VERSION:
            return None
        return LectureIndex.model_validate(data)

    def get_graph(self, user_id: UUID, lecture_id: UUID) -> "LectureGraph | None":
        from app.graph import GRAPH_VERSION, LectureGraph

        data = _read_json(self.lecture_dir(user_id, lecture_id) / "graph.json")
        if data is None or data.get("version") != GRAPH_VERSION:
            return None
        return LectureGraph.model_validate(data)

    def course_lectures(self, user_id: UUID, course_id: UUID) -> list[LectureRecord]:
        """This user's lectures in the course, in course order."""
        root = self.root / "users" / str(user_id) / "lectures"
        if not root.is_dir():
            return []
        records = []
        for path in root.glob("*/lecture.json"):
            data = _read_json(path)
            if data is None:
                continue
            record = LectureRecord.model_validate(data)
            if record.course_id == course_id:
                records.append(record)
        return sorted(records, key=lambda r: (r.order_index, r.title))

    def slide_path(self, user_id: UUID, lecture_id: UUID, slide: int) -> Path | None:
        path = self.slides_dir(user_id, lecture_id) / f"{slide}.png"
        return path if path.is_file() else None


def _write_json(path: Path, data) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=path.parent, suffix=".tmp")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(data, f, ensure_ascii=False)
        _replace(tmp, path)
    except BaseException:
        Path(tmp).unlink(missing_ok=True)
        raise


# On Windows, os.replace fails with "Access is denied" while another thread (a job
# poll reading the same file) or a virus scanner has the target open (issue #99).
REPLACE_WAITS = (0.05, 0.05, 0.1, 0.1, 0.2, 0.2, 0.3, 0.3, 0.5)  # ~1.8 s in total


def _replace(src: str, dst: Path, sleep=time.sleep) -> None:
    for wait in (*REPLACE_WAITS, None):
        try:
            os.replace(src, dst)
            return
        except PermissionError:
            if wait is None:
                raise
            sleep(wait)


def _read_json(path: Path):
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except FileNotFoundError:
        return None


_store: Store | None = None


def get_store() -> Store:
    global _store
    if _store is None or _store.root != Path(settings.data_dir):
        _store = Store(Path(settings.data_dir))
    return _store
