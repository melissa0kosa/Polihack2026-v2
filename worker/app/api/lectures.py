"""Worker HTTP API (docs/contracts.md 3.3)."""

import json
import logging
import mimetypes
from datetime import UTC, datetime, timedelta
from typing import Annotated
from uuid import UUID, uuid4

from fastapi import APIRouter, Depends, File, Form, UploadFile
from fastapi.responses import FileResponse
from pydantic import BaseModel, Field, ValidationError

from app.api.errors import ApiError, not_found
from app.auth import current_user
from app.config import settings
from app.extract import SUPPORTED_MIME_TYPES
from app.jobs import get_runner, new_job
from app.store import JobStatus, LectureRecord, get_store
from app.supabase import get_writer

log = logging.getLogger(__name__)
router = APIRouter(prefix="/v1")

CurrentUser = Annotated[UUID, Depends(current_user)]

MB = 1024 * 1024
DOC_LIMIT = 50 * MB
MEDIA_LIMIT = 200 * MB
CHUNK = 1 * MB

# Common non-standard MIME types sent by browsers/OSes, mapped to contract types (3.2).
MIME_ALIASES = {
    "audio/x-wav": "audio/wav",
    "audio/wave": "audio/wav",
    "audio/vnd.wave": "audio/wav",
    "audio/mp3": "audio/mpeg",
    "audio/x-m4a": "audio/mp4",
    "audio/m4a": "audio/mp4",
    "application/ogg": "audio/ogg",
}


class UploadMetadata(BaseModel):
    lecture_id: UUID
    course_id: UUID
    title: str = Field(min_length=1)
    order_index: int = Field(ge=0)
    output_language: str = Field(min_length=2, max_length=35)
    source_language: str = "auto"
    compare_lecture_ids: list[UUID] = Field(default=[], max_length=200)  # #140


def _mime_type(upload: UploadFile) -> str:
    mime = (upload.content_type or "").split(";")[0].strip().lower()
    if not mime or mime == "application/octet-stream":
        mime = (mimetypes.guess_type(upload.filename or "")[0] or "").lower()
        if (upload.filename or "").lower().endswith(".pptx"):
            mime = "application/vnd.openxmlformats-officedocument.presentationml.presentation"
    return MIME_ALIASES.get(mime, mime)


def _refuse_paused_moodle(lecture_id: UUID) -> None:
    """While `pause_moodle` is on, Moodle lectures wait (quota_exceeded, no AI call)."""
    if not settings.pause_moodle:
        return
    writer = get_writer()
    if writer is None:
        return
    try:
        origin = writer.lecture_origin(lecture_id)
    except Exception as exc:  # never block an upload because the lookup failed
        log.warning("Origin of lecture %s unknown, processing it: %s", lecture_id, exc)
        return
    if origin == "moodle":
        retry_at = datetime.now(UTC) + timedelta(minutes=settings.pause_retry_minutes)
        raise ApiError(
            429,
            "quota_exceeded",
            "Moodle lectures are paused for now to save AI credits; try again later.",
            retry_at,
        )


@router.post("/lectures", status_code=202)
def upload_lecture(
    file: Annotated[UploadFile, File()],
    metadata: Annotated[str, Form()],
    user_id: CurrentUser,
):
    try:
        meta = UploadMetadata.model_validate(json.loads(metadata))
    except (json.JSONDecodeError, ValidationError) as exc:
        raise ApiError(400, "invalid_request", f"Invalid metadata: {exc}") from exc

    _refuse_paused_moodle(meta.lecture_id)

    mime = _mime_type(file)
    if mime not in SUPPORTED_MIME_TYPES:
        raise ApiError(
            415,
            "unsupported_file_type",
            "Only PDF, PPTX, MP3, MP4, OGG and WAV files are supported.",
        )
    limit = MEDIA_LIMIT if mime.startswith(("audio/", "video/")) else DOC_LIMIT

    store = get_store()
    job_id = uuid4()
    destination = store.uploads_dir() / f"{job_id}.upload"
    size = 0
    try:
        with destination.open("wb") as out:
            while chunk := file.file.read(CHUNK):
                size += len(chunk)
                if size > limit:
                    raise ApiError(
                        413, "file_too_large", f"The file is larger than {limit // MB} MB."
                    )
                out.write(chunk)
    except BaseException:
        destination.unlink(missing_ok=True)
        raise
    if size == 0:
        destination.unlink(missing_ok=True)
        raise ApiError(400, "invalid_request", "The uploaded file is empty.")

    job = new_job(meta.lecture_id, user_id, job_id)
    record = LectureRecord(
        id=meta.lecture_id,
        user_id=user_id,
        course_id=meta.course_id,
        title=meta.title,
        order_index=meta.order_index,
        output_language=meta.output_language,
        requested_source_language=meta.source_language,
        compare_lecture_ids=[i for i in meta.compare_lecture_ids if i != meta.lecture_id],
        job_id=job_id,
        status=JobStatus.QUEUED,
    )
    store.save_job(job)
    store.start_lecture(record)  # re-upload replaces previous results
    get_runner().submit(job, record, destination, mime)
    return {"job_id": str(job_id), "lecture_id": str(meta.lecture_id), "status": "queued"}


@router.get("/jobs/{job_id}")
def job_status(job_id: UUID, user_id: CurrentUser):
    job = get_store().get_job(job_id)
    if job is None or job.user_id != user_id:
        raise not_found("Job")
    return {
        "job_id": str(job.job_id),
        "lecture_id": str(job.lecture_id),
        "status": job.status.value,
        "stage": job.stage.value,
        "progress": job.progress,
        "error": job.error.model_dump(mode="json", exclude_none=True) if job.error else None,
        "duplicate_of": str(job.duplicate_of) if job.duplicate_of else None,
    }


def _ready_lecture(user_id: UUID, lecture_id: UUID) -> LectureRecord:
    record = get_store().get_lecture(user_id, lecture_id)
    if record is None or record.status == JobStatus.DUPLICATE:
        raise not_found("Lecture")  # a duplicate has no results of its own (#140)
    if record.status == JobStatus.FAILED:
        raise ApiError(409, "not_ready", f"Processing failed ({record.error_code}).")
    if record.status != JobStatus.READY:
        raise ApiError(409, "not_ready", "The lecture is still being processed.")
    return record


@router.get("/lectures/{lecture_id}/notes")
def lecture_notes(lecture_id: UUID, user_id: CurrentUser):
    record = _ready_lecture(user_id, lecture_id)
    note = get_store().get_note(user_id, lecture_id)
    if note is None:
        raise not_found("Notes")
    return {
        "lecture": {
            "id": str(record.id),
            "suggested_title": record.suggested_title,
            "source_language": record.source_language,
            "output_language": record.output_language,
            "slide_count": record.slide_count,
            "duration_sec": record.duration_sec,
            "estimated_minutes": record.estimated_minutes,
        },
        "note": note.model_dump(mode="json"),
    }


@router.get("/lectures/{lecture_id}/flashcards")
def lecture_flashcards(lecture_id: UUID, user_id: CurrentUser):
    _ready_lecture(user_id, lecture_id)
    cards = get_store().get_flashcards(user_id, lecture_id)
    if cards is None:
        raise not_found("Flashcards")
    return {"lecture_id": str(lecture_id), "flashcards": [c.model_dump(mode="json") for c in cards]}


@router.get("/lectures/{lecture_id}/quiz")
def lecture_quiz(lecture_id: UUID, user_id: CurrentUser):
    _ready_lecture(user_id, lecture_id)
    questions = get_store().get_quiz(user_id, lecture_id)
    if questions is None:
        raise not_found("Quiz")
    return {
        "lecture_id": str(lecture_id),
        "questions": [q.model_dump(mode="json") for q in questions],
    }


@router.get("/lectures/{lecture_id}/concept-links")
def lecture_concept_links(lecture_id: UUID, user_id: CurrentUser):
    """Links owned by this lecture (#173). Empty when the lecture has none (older lectures,
    or building the links failed): links are optional, the lecture is still ready."""
    _ready_lecture(user_id, lecture_id)
    graph = get_store().get_graph(user_id, lecture_id)
    links = graph.links if graph is not None else []
    return {
        "lecture_id": str(lecture_id),
        "links": [link.model_dump(mode="json") for link in links],
    }


@router.get("/lectures/{lecture_id}/slides/{slide}")
def lecture_slide(lecture_id: UUID, slide: int, user_id: CurrentUser):
    if slide < 1:
        raise not_found("Slide")
    record = get_store().get_lecture(user_id, lecture_id)
    path = get_store().slide_path(user_id, lecture_id, slide) if record else None
    if path is None:
        raise not_found("Slide")
    return FileResponse(path, media_type="image/png")
