"""The worker's copy in Supabase Storage survives a wiped disk (issue #218)."""

import shutil
from datetime import UTC, datetime
from uuid import uuid4

import httpx

from app.blobstore import BlobStore
from app.store import Job, JobStatus, LectureRecord, Store
from tests.test_api import USER, fake_note


class FakeMirror:
    def __init__(self):
        self.objects: dict[str, bytes] = {}

    def put(self, key, data, content_type="application/json"):
        self.objects[key] = data
        return True

    def get(self, key):
        return self.objects.get(key)

    def delete(self, keys):
        for k in keys:
            self.objects.pop(k, None)

    def list(self, prefix):
        prefix = prefix.rstrip("/") + "/"
        return sorted(
            {k[len(prefix) :].split("/")[0] for k in self.objects if k.startswith(prefix)}
        )


def record(course_id=None, job_id=None, status=JobStatus.READY):
    return LectureRecord(
        id=uuid4(),
        user_id=USER,
        course_id=course_id or uuid4(),
        title="t",
        order_index=0,
        output_language="en",
        requested_source_language="auto",
        job_id=job_id or uuid4(),
        status=status,
    )


def wipe(tmp_path):
    shutil.rmtree(tmp_path / "data")


def test_results_and_slides_come_back_after_a_wiped_disk(tmp_path):
    mirror = FakeMirror()
    store = Store(tmp_path / "data", mirror)
    rec = record()
    store.start_lecture(rec)
    slides = tmp_path / "work" / "slides"
    slides.mkdir(parents=True)
    (slides / "1.png").write_bytes(b"png1")
    assert store.save_results(rec, fake_note(rec.id), [], [], slides_src=slides, text=["a b c"])
    assert f"users/{USER}/lectures/{rec.id}/slides/1.png" in mirror.objects

    wipe(tmp_path)
    fresh = Store(tmp_path / "data", mirror)  # what the worker sees after a Render restart
    assert fresh.get_lecture(USER, rec.id).status == JobStatus.READY
    assert fresh.get_note(USER, rec.id).lecture_id == rec.id
    assert fresh.get_text(USER, rec.id) == ["a b c"]
    assert fresh.get_flashcards(USER, rec.id) == []
    assert fresh.slide_path(USER, rec.id, 1).read_bytes() == b"png1"
    assert fresh.slide_path(USER, rec.id, 2) is None


def test_course_lectures_are_listed_from_the_mirror(tmp_path):
    mirror = FakeMirror()
    store = Store(tmp_path / "data", mirror)
    course = uuid4()
    a, b = record(course), record(course)
    other = record()
    for r in (a, b, other):
        store.start_lecture(r)
    wipe(tmp_path)
    fresh = Store(tmp_path / "data", mirror)
    assert {r.id for r in fresh.course_lectures(USER, course)} == {a.id, b.id}


def test_a_new_upload_removes_the_old_copies_too(tmp_path):
    mirror = FakeMirror()
    store = Store(tmp_path / "data", mirror)
    rec = record()
    store.start_lecture(rec)
    slides = tmp_path / "work" / "slides"
    slides.mkdir(parents=True)
    (slides / "1.png").write_bytes(b"png1")
    store.save_results(rec, fake_note(rec.id), [], [], slides_src=slides)
    newer = rec.model_copy(update={"job_id": uuid4()})
    store.start_lecture(newer)
    leftovers = [k for k in mirror.objects if str(rec.id) in k and not k.endswith("lecture.json")]
    assert leftovers == []


def test_a_job_interrupted_by_a_restart_reads_as_failed(tmp_path):
    mirror = FakeMirror()
    store = Store(tmp_path / "data", mirror)
    now = datetime.now(UTC)
    job = Job(job_id=uuid4(), lecture_id=uuid4(), user_id=USER, created_at=now, updated_at=now)
    job.status = JobStatus.PROCESSING
    store.save_job(job)
    assert store.get_job(job.job_id).status == JobStatus.PROCESSING  # same disk: still running

    wipe(tmp_path)
    fresh = Store(tmp_path / "data", mirror)
    got = fresh.get_job(job.job_id)
    assert got.status == JobStatus.FAILED and got.error.code == "internal_error"
    done = Job(job_id=uuid4(), lecture_id=uuid4(), user_id=USER, created_at=now, updated_at=now)
    done.status = JobStatus.READY
    fresh.save_job(done)
    wipe(tmp_path)
    assert Store(tmp_path / "data", mirror).get_job(done.job_id).status == JobStatus.READY


def test_without_a_mirror_nothing_changes(tmp_path):
    store = Store(tmp_path / "data")
    rec = record()
    store.start_lecture(rec)
    wipe(tmp_path)
    assert Store(tmp_path / "data").get_lecture(USER, rec.id) is None


def test_blobstore_talks_to_supabase_storage():
    seen = []

    def handler(request: httpx.Request) -> httpx.Response:
        seen.append((request.method, request.url.path, request.headers.get("x-upsert")))
        assert request.headers["authorization"] == "Bearer secret"
        if request.method == "GET":
            if request.url.path.endswith("missing.json"):
                return httpx.Response(400, json={"error": "not_found"})
            return httpx.Response(200, content=b"{}")
        if "/object/list/" in request.url.path:
            return httpx.Response(200, json=[{"name": "a", "id": None}, {"name": "b.json"}])
        return httpx.Response(200, json={})

    blobs = BlobStore(
        "https://x.supabase.co/",
        "secret",
        "worker-files",
        httpx.Client(transport=httpx.MockTransport(handler)),
    )
    assert blobs.put("users/u/l/index.json", b"{}")
    assert blobs.get("users/u/l/index.json") == b"{}"
    assert blobs.get("users/u/l/missing.json") is None
    assert blobs.list("users/u") == ["a", "b.json"]
    blobs.delete(["users/u/l/index.json"])
    assert seen[0] == ("POST", "/storage/v1/object/worker-files/users/u/l/index.json", "true")
    assert ("POST", "/storage/v1/object/list/worker-files", None) in seen
    assert ("DELETE", "/storage/v1/object/worker-files", None) in seen


def test_storage_errors_never_break_the_worker():
    def down(request):
        raise httpx.ConnectError("offline")

    blobs = BlobStore(
        "https://x.supabase.co", "k", "b", httpx.Client(transport=httpx.MockTransport(down))
    )
    assert blobs.put("k", b"x") is False
    assert blobs.get("k") is None and blobs.list("p") == []
    blobs.delete(["k"])  # no exception
