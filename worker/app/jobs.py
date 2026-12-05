"""Background processing: upload -> extract -> notes -> flashcards/quiz -> save -> Supabase.

Jobs run in a small thread pool (JOB_WORKERS). Progress is stored in the job record, which
`GET /v1/jobs/{id}` reads. A job whose lecture was re-uploaded meanwhile finishes without
saving anything (the newest upload wins).
"""

import gc
import logging
import shutil
from concurrent.futures import ThreadPoolExecutor
from datetime import UTC, datetime
from pathlib import Path
from uuid import UUID

from app.chat.embed import get_embedder
from app.chat.index import build_index
from app.config import settings
from app.dedupe import find_duplicate, units
from app.extract import ExtractionError, SourceKind, extract_file
from app.generate.cards import generate_cards
from app.generate.notes import generate_notes
from app.graph import build_lecture_graph
from app.llm import GenerationError
from app.store import Job, JobError, JobStatus, LectureRecord, Stage, Store, get_store
from app.supabase import sync_in_background

log = logging.getLogger(__name__)

MEDIA_PREFIXES = ("audio/", "video/")

PROGRESS = {
    Stage.QUEUED: 0.0,
    Stage.EXTRACTING: 0.05,
    Stage.TRANSCRIBING: 0.1,
    Stage.GENERATING_NOTES: 0.35,
    Stage.GENERATING_CARDS: 0.7,
    Stage.SAVING: 0.9,
    Stage.DONE: 1.0,
}


def now() -> datetime:
    return datetime.now(UTC)


class JobRunner:
    def __init__(self, store: Store, workers: int):
        self.store = store
        self.executor = ThreadPoolExecutor(max_workers=max(1, workers), thread_name_prefix="job")

    def submit(self, job: Job, record: LectureRecord, upload: Path, mime_type: str) -> None:
        self.executor.submit(self._run_safely, job, record, upload, mime_type)

    def _run_safely(self, job, record, upload, mime_type) -> None:
        try:
            self.run(job, record, upload, mime_type)
        except Exception:  # never let a worker thread die silently
            log.exception("Job %s crashed", job.job_id)
            self._fail(job, record, "internal_error", "Unexpected worker error.")
        finally:
            _remove(upload)
            shutil.rmtree(self.store.work_dir(job.job_id), ignore_errors=True)

    def run(self, job: Job, record: LectureRecord, upload: Path, mime_type: str) -> None:
        store = self.store
        is_media = mime_type.startswith(MEDIA_PREFIXES)
        self._stage(job, Stage.TRANSCRIBING if is_media else Stage.EXTRACTING, JobStatus.PROCESSING)
        record.status = JobStatus.PROCESSING
        # Only final states (ready/failed) go to Supabase: a delayed "processing" write could
        # otherwise land after "ready". The app follows progress through GET /v1/jobs.
        store.update_lecture_if_current(record)

        work_dir = store.work_dir(job.job_id)
        language = record.requested_source_language
        try:
            extraction = extract_file(
                upload,
                mime_type,
                work_dir,
                language=None if language in ("", "auto") else language,
            )
        except ExtractionError as exc:
            self._fail(job, record, exc.code.value, exc.message)
            return

        text = units(extraction)
        duplicate_of = self._duplicate_of(record, extraction.kind, text)
        if duplicate_of is not None:
            self._duplicate(job, record, duplicate_of)
            return

        try:
            self._stage(job, Stage.GENERATING_NOTES)
            notes = generate_notes(extraction, record.id, record.output_language)
            self._stage(job, Stage.GENERATING_CARDS)
            cards = generate_cards(extraction, notes.note, record.course_id)
        except GenerationError as exc:
            self._fail(job, record, exc.code, exc.message, getattr(exc, "retry_at", None))
            return

        self._stage(job, Stage.SAVING)
        record.status = JobStatus.READY
        record.error_code = None
        record.suggested_title = notes.suggested_title or None
        record.source_language = extraction.source_language
        if extraction.kind == SourceKind.SLIDES:
            record.slide_count = extraction.slide_count
        else:
            record.duration_sec = extraction.duration_sec
        record.estimated_minutes = extraction.estimated_minutes
        record.processed_at = now()
        index = _build_index(extraction, record)
        graph = _build_graph(extraction, notes.note, record, store)
        saved = store.save_results(
            record,
            notes.note,
            cards.flashcards,
            cards.questions,
            slides_src=work_dir / "slides",
            index=index,
            text=text,
            graph=graph,
        )
        if not saved:
            log.info(
                "Lecture %s was re-uploaded during job %s; results dropped", record.id, job.job_id
            )
        else:
            results = (notes.note, cards.flashcards, cards.questions)
            sync_in_background(
                record.model_copy(),
                results,
                self._current(record),
                links=graph.links if graph is not None else None,
            )
        job.status = JobStatus.READY
        self._stage(job, Stage.DONE)

    # --- helpers -------------------------------------------------------------------------

    def _current(self, record: LectureRecord):
        def still_current() -> bool:
            current = self.store.get_lecture(record.user_id, record.id)
            return (
                current is not None
                and current.job_id == record.job_id
                and current.status == record.status
            )

        return still_current

    def _stage(self, job: Job, stage: Stage, status: JobStatus | None = None) -> None:
        job.stage = stage
        job.progress = PROGRESS[stage]
        if status is not None:
            job.status = status
        job.updated_at = now()
        try:
            self.store.save_job(job)
        except PermissionError:
            # (#99) A progress update may be skipped: the next save carries it. The final
            # state may not: the app would poll a "processing" job forever.
            if stage == Stage.DONE:
                raise
            log.warning("Job %s: could not save stage %s; continuing", job.job_id, stage)

    def _duplicate_of(self, record: LectureRecord, kind, text: list[str]) -> UUID | None:
        """A ready lecture of the same user and course with the same content (#140)."""
        candidates = {}
        for other_id in record.compare_lecture_ids:
            other = self.store.get_lecture(record.user_id, other_id)
            if other is None or other.status != JobStatus.READY:
                continue
            # Not filtered by course_id: after merge_courses the app may send lectures first
            # uploaded under the other course (contracts 3.3).
            other_text = self.store.get_text(record.user_id, other_id)
            if other_text:
                candidates[other_id] = other_text
        return find_duplicate(text, kind, candidates) if candidates else None

    def _duplicate(self, job: Job, record: LectureRecord, duplicate_of: UUID) -> None:
        log.info(
            "Job %s: lecture %s duplicates %s; nothing generated",
            job.job_id,
            record.id,
            duplicate_of,
        )
        job.status = JobStatus.DUPLICATE
        job.duplicate_of = duplicate_of
        job.stage = Stage.DONE
        job.progress = 1.0
        job.updated_at = now()
        self.store.save_job(job)
        record.status = JobStatus.DUPLICATE
        record.duplicate_of = duplicate_of
        record.error_code = None
        record.processed_at = now()
        if self.store.update_lecture_if_current(record):
            sync_in_background(record.model_copy(), None, self._current(record))

    def _fail(
        self,
        job: Job,
        record: LectureRecord,
        code: str,
        message: str,
        retry_at: datetime | None = None,
    ) -> None:
        log.warning("Job %s failed: %s (%s)", job.job_id, code, message)
        job.status = JobStatus.FAILED
        job.error = JobError(code=code, message=message, retry_at=retry_at)
        job.updated_at = now()
        self.store.save_job(job)
        record.status = JobStatus.FAILED
        record.error_code = code
        record.processed_at = now()
        if self.store.update_lecture_if_current(record):
            sync_in_background(record.model_copy(), None, self._current(record))


def _remove(path: Path) -> None:
    """Delete an upload. On Windows a file a parser just failed on can still be open until
    its objects are garbage-collected, so collect once and retry."""
    for attempt in range(2):
        try:
            path.unlink(missing_ok=True)
            return
        except OSError as exc:
            if attempt == 0:
                gc.collect()
            else:
                log.warning("Could not delete upload %s: %s", path.name, exc)


def recover_interrupted_jobs(store: Store) -> int:
    """On startup: jobs that were running when the worker stopped are marked failed, and
    leftover uploads and work folders are removed."""
    for leftover in (store.root / "uploads", store.root / "work"):
        shutil.rmtree(leftover, ignore_errors=True)
    count = 0
    for job in store.unfinished_jobs():
        job.status = JobStatus.FAILED
        job.error = JobError(
            code="internal_error", message="The worker restarted; upload the lecture again."
        )
        job.updated_at = now()
        store.save_job(job)
        record = store.get_lecture(job.user_id, job.lecture_id)
        if record is not None and record.job_id == job.job_id:
            record.status = JobStatus.FAILED
            record.error_code = "internal_error"
            store.save_lecture(record)
        count += 1
    return count


_runner: JobRunner | None = None


def get_runner() -> JobRunner:
    global _runner
    store = get_store()
    if _runner is None or _runner.store is not store:
        _runner = JobRunner(store, settings.job_workers)
    return _runner


def new_job(lecture_id: UUID, user_id: UUID, job_id: UUID) -> Job:
    t = now()
    return Job(job_id=job_id, lecture_id=lecture_id, user_id=user_id, created_at=t, updated_at=t)


def _build_index(extraction, record: LectureRecord):
    """Chat search index (#72). Never fails the job: without it the lecture is still ready,
    chat just can't use it (contract #71: 409 not_ready)."""
    try:
        return build_index(
            extraction, record.id, record.suggested_title or record.title, get_embedder()
        )
    except Exception:
        log.exception("Lecture %s: building the chat index failed", record.id)
        return None


def _build_graph(extraction, note, record: LectureRecord, store: Store):
    """Concept links (#173). Never fails the job: without them the lecture is still ready."""

    def earlier():
        for other in store.course_lectures(record.user_id, record.course_id):
            if other.id == record.id or other.status != JobStatus.READY:
                continue
            graph = store.get_graph(record.user_id, other.id)
            if graph is not None:
                yield other.id, graph.concepts

    try:
        return build_lecture_graph(extraction, note, record.course_id, get_embedder(), earlier)
    except Exception:
        log.exception("Lecture %s: building the concept links failed", record.id)
        return None
