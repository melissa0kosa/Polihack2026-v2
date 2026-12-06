"""Writes generated content to Supabase (PostgREST) with the service-role key.

Contract v2 (#27): the worker writes only worker-owned columns of `lectures`, and replaces a
lecture's notes, flashcards and quiz questions by soft-deleting the old rows (`deleted_at`)
before inserting the new ones. `user_id` always comes from the verified token.

The app creates the `lectures` row and syncs it. If the worker finishes before that row
reaches Supabase, the write is retried in the background for a while.
"""

import logging
import threading
import time
from datetime import UTC, datetime
from uuid import UUID

import httpx

from app.config import settings
from app.models import ConceptLink, Flashcard, Note, QuizQuestion
from app.store import LectureRecord

log = logging.getLogger(__name__)

# Background retries while the app has not synced the lecture row yet (~10 minutes).
RETRY_DELAYS = [10, 20, 30, 60, 60, 120, 120, 180]


class LectureNotSynced(Exception):
    """The lectures row does not exist in Supabase (yet)."""


class SupabaseError(Exception):
    pass


class SupabaseWriter:
    def __init__(self, url: str, service_key: str, client: httpx.Client | None = None):
        self.base = url.rstrip("/") + "/rest/v1"
        self.client = client or httpx.Client(timeout=30.0)
        self.headers = {
            "apikey": service_key,
            "Authorization": f"Bearer {service_key}",
            "Content-Type": "application/json",
        }

    # --- lectures ------------------------------------------------------------------------

    def lecture_origin(self, lecture_id: UUID) -> str | None:
        """`moodle` or `folder` from the lecture's source file; None when not found."""
        response = self.client.get(
            f"{self.base}/lectures",
            headers=self.headers,
            params={"id": f"eq.{lecture_id}", "select": "source_file_id"},
        )
        self._check(response, "read lecture")
        rows = response.json()
        if not rows or not rows[0].get("source_file_id"):
            return None
        response = self.client.get(
            f"{self.base}/source_files",
            headers=self.headers,
            params={"id": f"eq.{rows[0]['source_file_id']}", "select": "origin"},
        )
        self._check(response, "read source file")
        rows = response.json()
        return rows[0].get("origin") if rows else None

    def update_lecture(self, record: LectureRecord) -> None:
        """Worker-owned lecture columns. Raises LectureNotSynced if the row is missing."""
        fields = {
            "status": record.status.value,
            "job_id": str(record.job_id),
            "error_code": record.error_code,
            "source_language": record.source_language,
            "slide_count": record.slide_count,
            "duration_sec": record.duration_sec,
            "estimated_minutes": record.estimated_minutes,
            "processed_at": record.processed_at.isoformat() if record.processed_at else None,
            "suggested_title": record.suggested_title,
        }
        if record.duplicate_of is not None:
            fields["duplicate_of"] = str(record.duplicate_of)  # contract v6 (#140)
        response = self._patch_lecture(record, fields)
        if response.status_code == 400 and "suggested_title" in response.text:
            # Contract v2 column not migrated yet: write the rest.
            fields.pop("suggested_title")
            response = self._patch_lecture(record, fields)
        self._check(response, "update lecture")
        if not response.json():
            raise LectureNotSynced(str(record.id))

    def _patch_lecture(self, record: LectureRecord, fields: dict) -> httpx.Response:
        return self.client.patch(
            f"{self.base}/lectures",
            params={"id": f"eq.{record.id}", "user_id": f"eq.{record.user_id}"},
            headers={**self.headers, "Prefer": "return=representation"},
            json=fields,
        )

    # --- results -------------------------------------------------------------------------

    def replace_results(
        self,
        user_id: UUID,
        record: LectureRecord,
        note: Note,
        flashcards: list[Flashcard],
        questions: list[QuizQuestion],
    ) -> None:
        now = datetime.now(UTC).isoformat()
        scope = {
            "lecture_id": f"eq.{record.id}",
            "user_id": f"eq.{user_id}",
            "deleted_at": "is.null",
        }
        for table in ("notes", "flashcards", "quiz_questions"):
            response = self.client.patch(
                f"{self.base}/{table}",
                params=scope,
                headers={**self.headers, "Prefer": "return=minimal"},
                json={"deleted_at": now},
            )
            self._check(response, f"soft-delete old {table}")

        # Upsert on id with deleted_at=null: a retry after a partial write is idempotent.
        user = {"user_id": str(user_id), "deleted_at": None}
        self._upsert("notes", [{**note.model_dump(mode="json"), **user}])
        self._upsert("flashcards", [{**c.model_dump(mode="json"), **user} for c in flashcards])
        self._upsert("quiz_questions", [{**q.model_dump(mode="json"), **user} for q in questions])

    def replace_concept_links(
        self, user_id: UUID, record: LectureRecord, links: list[ConceptLink]
    ) -> None:
        """Soft-delete this lecture's old links, then upsert the new ones (#173)."""
        response = self.client.patch(
            f"{self.base}/concept_links",
            params={
                "from_lecture_id": f"eq.{record.id}",
                "user_id": f"eq.{user_id}",
                "deleted_at": "is.null",
            },
            headers={**self.headers, "Prefer": "return=minimal"},
            json={"deleted_at": datetime.now(UTC).isoformat()},
        )
        self._check(response, "soft-delete old concept_links")
        user = {"user_id": str(user_id), "deleted_at": None}
        self._upsert("concept_links", [{**link.model_dump(mode="json"), **user} for link in links])

    def _upsert(self, table: str, rows: list[dict]) -> None:
        if not rows:
            return
        response = self.client.post(
            f"{self.base}/{table}",
            params={"on_conflict": "id"},
            headers={**self.headers, "Prefer": "return=minimal,resolution=merge-duplicates"},
            json=rows,
        )
        if response.status_code == 409 and '"23503"' in response.text:
            raise LectureNotSynced(table)  # foreign key: lecture/course row missing
        self._check(response, f"insert {table}")

    @staticmethod
    def _check(response: httpx.Response, action: str) -> None:
        if response.status_code >= 300:
            raise SupabaseError(
                f"Supabase {action} failed ({response.status_code}): {response.text[:300]}"
            )


_writer: SupabaseWriter | None = None


def get_writer() -> SupabaseWriter | None:
    """None when Supabase is not configured (local demo: results stay in the worker)."""
    global _writer
    if not (settings.supabase_url and settings.supabase_service_key):
        return None
    if _writer is None:
        _writer = SupabaseWriter(settings.supabase_url, settings.supabase_service_key)
    return _writer


def sync_lecture(
    record: LectureRecord,
    results: tuple[Note, list[Flashcard], list[QuizQuestion]] | None,
    *,
    writer: SupabaseWriter | None = None,
    sleep=time.sleep,
    delays: list[int] = RETRY_DELAYS,
    still_current=lambda: True,
    links: list[ConceptLink] | None = None,
) -> bool:
    """Write the lecture status (and results) to Supabase, retrying while the row is missing.

    Returns True when written. Never raises: Supabase problems must not fail the job, the app
    already gets the results from the worker's GET endpoints.
    """
    writer = writer or get_writer()
    if writer is None:
        return False
    for attempt, delay in enumerate([0, *delays]):
        if delay:
            sleep(delay)
        if not still_current():
            log.info("Lecture %s was re-uploaded; dropping stale Supabase write", record.id)
            return False
        try:
            if results is not None:
                writer.replace_results(record.user_id, record, *results)
            writer.update_lecture(record)
            _sync_links(writer, record, links)
            return True
        except LectureNotSynced:
            log.info("Lecture %s not in Supabase yet (attempt %d)", record.id, attempt + 1)
        except (SupabaseError, httpx.HTTPError) as exc:
            log.warning("Supabase write for lecture %s failed: %s", record.id, exc)
    log.error("Gave up writing lecture %s to Supabase", record.id)
    return False


def _sync_links(writer, record: LectureRecord, links: list[ConceptLink] | None) -> None:
    """Concept links (#173) are optional: a failure here never undoes the lecture's sync.
    Off until the `concept_links` table exists in Supabase (SYNC_CONCEPT_LINKS)."""
    if links is None or not settings.sync_concept_links:
        return
    try:
        writer.replace_concept_links(record.user_id, record, links)
    except (SupabaseError, LectureNotSynced, httpx.HTTPError) as exc:
        log.warning("Concept links for lecture %s not written: %s", record.id, exc)


def sync_in_background(record: LectureRecord, results, still_current, links=None) -> None:
    if get_writer() is None:
        return
    threading.Thread(
        target=sync_lecture,
        args=(record, results),
        kwargs={"still_current": still_current, "links": links},
        name=f"supabase-sync-{record.id}",
        daemon=True,
    ).start()
