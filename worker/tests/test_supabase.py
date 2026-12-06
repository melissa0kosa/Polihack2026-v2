"""Supabase writer (PostgREST) against a fake server: columns, soft-delete, upsert, retries."""

import json
from datetime import UTC, datetime
from uuid import uuid4

import httpx

from app.store import JobStatus, LectureRecord
from app.supabase import LectureNotSynced, SupabaseWriter, sync_lecture
from tests.test_api import fake_note

USER = uuid4()


def record(**kw) -> LectureRecord:
    return LectureRecord(
        id=uuid4(),
        user_id=USER,
        course_id=uuid4(),
        title="t",
        order_index=0,
        output_language="en",
        requested_source_language="auto",
        job_id=uuid4(),
        status=JobStatus.READY,
        suggested_title="Heaps",
        slide_count=8,
        estimated_minutes=16,
        processed_at=datetime.now(UTC),
        **kw,
    )


class FakePostgrest:
    """Records requests; `lecture_exists` controls whether the lectures row is there."""

    def __init__(self, lecture_exists=True, suggested_title_column=True, fk_missing=False):
        self.lecture_exists = lecture_exists
        self.suggested_title_column = suggested_title_column
        self.fk_missing = fk_missing
        self.requests: list[httpx.Request] = []

    def handler(self, request: httpx.Request) -> httpx.Response:
        self.requests.append(request)
        table = request.url.path.rsplit("/", 1)[-1]
        body = json.loads(request.content) if request.content else None
        if request.method == "PATCH" and table == "lectures":
            if "suggested_title" in body and not self.suggested_title_column:
                return httpx.Response(
                    400,
                    json={
                        "code": "PGRST204",
                        "message": "Could not find the 'suggested_title' column",
                    },
                )
            return httpx.Response(200, json=[{"id": "x"}] if self.lecture_exists else [])
        if request.method == "PATCH":
            return httpx.Response(204)
        if request.method == "POST":
            if self.fk_missing:
                return httpx.Response(
                    409, json={"code": "23503", "message": "violates foreign key"}
                )
            return httpx.Response(201)
        return httpx.Response(500)

    def writer(self) -> SupabaseWriter:
        client = httpx.Client(transport=httpx.MockTransport(self.handler))
        return SupabaseWriter("https://proj.supabase.co", "service-key", client=client)


def test_lecture_update_writes_only_worker_columns_with_service_key():
    pg = FakePostgrest()
    r = record()
    pg.writer().update_lecture(r)
    (req,) = pg.requests
    assert (
        req.headers["apikey"] == "service-key"
        and req.headers["authorization"] == "Bearer service-key"
    )
    assert req.url.params["id"] == f"eq.{r.id}" and req.url.params["user_id"] == f"eq.{USER}"
    body = json.loads(req.content)
    assert set(body) == {
        "status",
        "job_id",
        "error_code",
        "source_language",
        "slide_count",
        "duration_sec",
        "estimated_minutes",
        "processed_at",
        "suggested_title",
    }
    assert body["status"] == "ready" and "title" not in body and "order_index" not in body


def test_missing_lecture_row_raises_not_synced():
    pg = FakePostgrest(lecture_exists=False)
    try:
        pg.writer().update_lecture(record())
    except LectureNotSynced:
        pass
    else:
        raise AssertionError("expected LectureNotSynced")


def test_suggested_title_is_skipped_until_the_v2_column_exists():
    pg = FakePostgrest(suggested_title_column=False)
    pg.writer().update_lecture(record())
    assert len(pg.requests) == 2 and "suggested_title" not in json.loads(pg.requests[1].content)


def test_results_soft_delete_old_rows_then_upsert_with_user_id():
    pg = FakePostgrest()
    r = record()
    note = fake_note(r.id)
    pg.writer().replace_results(USER, r, note, [], [])
    soft = [q for q in pg.requests if q.method == "PATCH"]
    assert [q.url.path.rsplit("/", 1)[-1] for q in soft] == [
        "notes",
        "flashcards",
        "quiz_questions",
    ]
    assert all(
        q.url.params["deleted_at"] == "is.null" and q.url.params["user_id"] == f"eq.{USER}"
        for q in soft
    )
    (insert,) = [q for q in pg.requests if q.method == "POST"]  # empty lists are not posted
    assert insert.url.params["on_conflict"] == "id"
    assert "merge-duplicates" in insert.headers["prefer"]
    (row,) = json.loads(insert.content)
    assert row["user_id"] == str(USER) and row["deleted_at"] is None and row["id"] == str(note.id)


def test_foreign_key_error_means_not_synced():
    pg = FakePostgrest(fk_missing=True)
    r = record()
    try:
        pg.writer().replace_results(USER, r, fake_note(r.id), [], [])
    except LectureNotSynced:
        pass
    else:
        raise AssertionError("expected LectureNotSynced")


def test_sync_retries_until_the_app_has_synced_the_lecture():
    pg = FakePostgrest(lecture_exists=False)
    sleeps = []

    def sleep(seconds):
        sleeps.append(seconds)
        if len(sleeps) == 2:
            pg.lecture_exists = True  # the app's sync pushed the row meanwhile

    r = record()
    assert sync_lecture(
        r, (fake_note(r.id), [], []), writer=pg.writer(), sleep=sleep, delays=[1, 2, 3]
    )
    assert sleeps == [1, 2]


def test_sync_gives_up_quietly_and_stops_when_reuploaded():
    pg = FakePostgrest(lecture_exists=False)
    assert (
        sync_lecture(record(), None, writer=pg.writer(), sleep=lambda s: None, delays=[1, 1])
        is False
    )
    assert len(pg.requests) == 3

    pg = FakePostgrest()
    assert sync_lecture(record(), None, writer=pg.writer(), still_current=lambda: False) is False
    assert pg.requests == []


def test_sync_survives_server_errors():
    def handler(request):
        raise httpx.ConnectError("down")

    writer = SupabaseWriter(
        "https://x", "k", client=httpx.Client(transport=httpx.MockTransport(handler))
    )
    assert sync_lecture(record(), None, writer=writer, sleep=lambda s: None, delays=[1]) is False


def test_sync_without_configuration_does_nothing(monkeypatch):
    from app.config import settings

    monkeypatch.setattr(settings, "supabase_url", "")
    assert sync_lecture(record(), None) is False


def _link(r):
    from app.models import ConceptLink, ConceptLinkType

    return ConceptLink(
        id=uuid4(),
        course_id=r.course_id,
        from_lecture_id=r.id,
        from_concept_id="k1",
        to_lecture_id=r.id,
        to_concept_id="k2",
        type=ConceptLinkType.PREREQUISITE,
    )


def _tables(pg):
    return [(q.method, q.url.path.rsplit("/", 1)[-1]) for q in pg.requests]


def test_concept_links_are_not_written_until_the_table_exists(monkeypatch):
    """#173: off by default (SYNC_CONCEPT_LINKS), so a missing table can't break sync."""
    from app.config import settings

    monkeypatch.setattr(settings, "sync_concept_links", False)
    pg = FakePostgrest()
    r = record()
    assert sync_lecture(r, (fake_note(r.id), [], []), writer=pg.writer(), links=[_link(r)])
    assert all(table != "concept_links" for _, table in _tables(pg))


def test_concept_links_replace_this_lectures_links_and_failures_are_ignored(monkeypatch):
    from app.config import settings

    monkeypatch.setattr(settings, "sync_concept_links", True)
    pg = FakePostgrest()
    r = record()
    assert sync_lecture(r, (fake_note(r.id), [], []), writer=pg.writer(), links=[_link(r)])
    soft = [q for q in pg.requests if q.url.path.endswith("/concept_links") and q.method == "PATCH"]
    assert soft[0].url.params["from_lecture_id"] == f"eq.{r.id}"
    (insert,) = [
        q for q in pg.requests if q.url.path.endswith("/concept_links") and q.method == "POST"
    ]
    (row,) = json.loads(insert.content)
    assert row["user_id"] == str(USER) and row["type"] == "prerequisite"

    def broken(request):  # e.g. the table doesn't exist yet: 404 from PostgREST
        if request.url.path.endswith("/concept_links"):
            return httpx.Response(404, json={"code": "42P01"})
        return pg.handler(request)

    client = httpx.Client(transport=httpx.MockTransport(broken))
    writer = SupabaseWriter("https://proj.supabase.co", "service-key", client=client)
    assert sync_lecture(r, (fake_note(r.id), [], []), writer=writer, links=[_link(r)])


def test_lecture_origin_reads_the_source_file():
    lecture, source = uuid4(), uuid4()

    def handler(request: httpx.Request) -> httpx.Response:
        if request.url.path.endswith("/lectures"):
            assert request.url.params["id"] == f"eq.{lecture}"
            return httpx.Response(200, json=[{"source_file_id": str(source)}])
        assert request.url.params["id"] == f"eq.{source}"
        return httpx.Response(200, json=[{"origin": "moodle"}])

    writer = SupabaseWriter(
        "https://x", "k", client=httpx.Client(transport=httpx.MockTransport(handler))
    )
    assert writer.lecture_origin(lecture) == "moodle"

    empty = SupabaseWriter(
        "https://x",
        "k",
        client=httpx.Client(transport=httpx.MockTransport(lambda r: httpx.Response(200, json=[]))),
    )
    assert empty.lecture_origin(lecture) is None
