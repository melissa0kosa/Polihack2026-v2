"""Worker HTTP API (contracts 3.x): auth, upload, jobs, results, errors, re-upload, restart."""

import json
import pathlib
import time
from datetime import UTC, datetime, timedelta
from uuid import UUID, uuid4

import jwt
import pytest
from cryptography.hazmat.primitives.asymmetric import ec
from fastapi.testclient import TestClient

from app import auth, jobs
from app import store as store_module
from app.config import settings
from app.extract import ExtractionError, ExtractionErrorCode
from app.generate.cards import CardsResult
from app.generate.notes import NotesResult
from app.llm import GenerationError
from app.main import app
from app.models import (
    BloomLevel,
    Citation,
    Difficulty,
    Flashcard,
    KeyConcept,
    Note,
    NoteBullet,
    NoteContent,
    NoteSection,
    NoteSummary,
    QuizOption,
    QuizQuestion,
)
from app.store import JobStatus, LectureRecord, Store
from tests.conftest import make_pdf

SUPABASE_URL = "https://proj.supabase.co"
ISSUER = SUPABASE_URL + "/auth/v1"
EC_KEY = ec.generate_private_key(ec.SECP256R1())
OTHER_EC_KEY = ec.generate_private_key(ec.SECP256R1())
USER, OTHER_USER = uuid4(), uuid4()


class FakeJWKS:
    """Stands in for PyJWKClient: serves the public half of EC_KEY as kid 'k1'."""

    def __init__(self):
        jwk = json.loads(jwt.algorithms.ECAlgorithm.to_jwk(EC_KEY.public_key()))
        self.key = jwt.PyJWK({**jwk, "kid": "k1", "alg": "ES256"})

    def get_signing_key_from_jwt(self, token):
        if jwt.get_unverified_header(token).get("kid") != "k1":
            raise jwt.PyJWKClientError("Unable to find a signing key that matches")
        return self.key


def token(user=USER, *, key=EC_KEY, alg="ES256", kid="k1", **claims) -> str:
    payload = {
        "sub": str(user),
        "aud": "authenticated",
        "iss": ISSUER,
        "exp": datetime.now(UTC) + timedelta(hours=1),
        "role": "authenticated",
        **claims,
    }
    return jwt.encode(payload, key, algorithm=alg, headers={"kid": kid})


def bearer(user=USER, **kw) -> dict:
    return {"Authorization": f"Bearer {token(user, **kw)}"}


class InlineExecutor:
    def submit(self, fn, *args):
        fn(*args)


@pytest.fixture
def client(monkeypatch, tmp_path):
    monkeypatch.setattr(settings, "supabase_url", SUPABASE_URL)
    monkeypatch.setattr(settings, "supabase_service_key", "")  # no Supabase writes
    monkeypatch.setattr(settings, "supabase_jwt_secret", "")
    monkeypatch.setattr(settings, "data_dir", str(tmp_path / "data"))
    monkeypatch.setattr(auth, "_jwks_client", lambda url: FakeJWKS())
    store_module._store = None
    jobs._runner = None
    jobs.get_runner().executor = InlineExecutor()  # run jobs synchronously
    with TestClient(app) as c:
        yield c
    store_module._store = None
    jobs._runner = None


# --- fake generation -------------------------------------------------------------------


def fake_note(lecture_id: UUID) -> Note:
    c = [Citation(lecture_id=lecture_id, slide=1)]
    return Note(
        id=uuid4(),
        lecture_id=lecture_id,
        language="en",
        content=NoteContent(
            summary=NoteSummary(text="Heaps.", citations=c),
            sections=[
                NoteSection(
                    id="s1", heading="h", bullets=[NoteBullet(id="s1b1", text="b", citations=c)]
                )
            ],
            key_concepts=[KeyConcept(id="k1", term="Heap", explanation="Tree.", citations=c)],
            glossary=[],
            exam_topics=[],
        ),
        verified=True,
        model="gemini-test",
        generated_at=datetime.now(UTC),
    )


@pytest.fixture
def fake_generation(monkeypatch):
    calls = {}

    def notes(extraction, lecture_id, output_language):
        calls["notes"] = (extraction, output_language)
        return NotesResult(note=fake_note(lecture_id), suggested_title="Heaps", dropped_items=0)

    def cards(extraction, note, course_id):
        c = [Citation(lecture_id=note.lecture_id, slide=1)]
        card = Flashcard(
            id=uuid4(),
            lecture_id=note.lecture_id,
            course_id=course_id,
            front="Q?",
            back="A.",
            bloom_level=BloomLevel.REMEMBER,
            citations=c,
        )
        question = QuizQuestion(
            id=uuid4(),
            lecture_id=note.lecture_id,
            course_id=course_id,
            question="Where?",
            options=[QuizOption(id=i, text=f"opt {i}") for i in "abcd"],
            correct_option_id="a",
            explanation="Because.",
            topic="Heaps",
            bloom_level=BloomLevel.APPLY,
            difficulty=Difficulty.EASY,
            citations=c,
        )
        return CardsResult(flashcards=[card], questions=[question], dropped=0, rejected=0)

    monkeypatch.setattr(jobs, "generate_notes", notes)
    monkeypatch.setattr(jobs, "generate_cards", cards)
    return calls


def metadata(lecture_id=None, course_id=None, **kw) -> str:
    return json.dumps(
        {
            "lecture_id": str(lecture_id or uuid4()),
            "course_id": str(course_id or uuid4()),
            "title": "Lecture 7.pdf",
            "order_index": 6,
            "output_language": "en",
            "source_language": "auto",
            **kw,
        }
    )


def upload(client, path, *, mime="application/pdf", meta=None, headers=None):
    with path.open("rb") as f:
        return client.post(
            "/v1/lectures",
            files={"file": (path.name, f, mime)},
            data={"metadata": meta or metadata()},
            headers=headers if headers is not None else bearer(),
        )


@pytest.fixture
def pdf(tmp_path):
    return make_pdf(tmp_path / "lecture.pdf", ["Heaps " * 30, "Insert is O(log n) " * 10])


# --- auth ------------------------------------------------------------------------------


def test_health_needs_no_token(client):
    assert client.get("/health").json() == {"status": "ok", "contract_version": 9}


@pytest.mark.parametrize(
    "headers",
    [
        {},
        {"Authorization": "Basic abc"},
        {"Authorization": "Bearer not-a-jwt"},
        bearer(exp=datetime.now(UTC) - timedelta(minutes=5)),
        bearer(aud="anon"),
        bearer(iss="https://evil.example/auth/v1"),
        bearer(key=OTHER_EC_KEY),  # signed with a key that is not in the JWKS
        bearer(kid="unknown"),
        bearer(key="secret-but-not-configured", alg="HS256"),
    ],
)
def test_bad_tokens_are_401_in_contract_format(client, headers):
    response = client.get(f"/v1/jobs/{uuid4()}", headers=headers)
    assert response.status_code == 401
    assert response.json()["error"]["code"] == "unauthorized"


def test_unsigned_token_is_rejected(client):
    unsigned = jwt.encode(
        {"sub": str(USER), "aud": "authenticated", "iss": ISSUER, "exp": time.time() + 60},
        None,
        algorithm="none",
    )
    r = client.get(f"/v1/jobs/{uuid4()}", headers={"Authorization": f"Bearer {unsigned}"})
    assert r.status_code == 401


def test_hs256_accepted_only_with_local_secret(client, monkeypatch):
    monkeypatch.setattr(settings, "supabase_jwt_secret", "local-dev-secret-with-enough-length!")
    good = bearer(key="local-dev-secret-with-enough-length!", alg="HS256")
    assert client.get(f"/v1/jobs/{uuid4()}", headers=good).status_code == 404  # authenticated
    wrong = bearer(key="another-secret-with-enough-length!!!", alg="HS256")
    assert client.get(f"/v1/jobs/{uuid4()}", headers=wrong).status_code == 401


def test_worker_without_supabase_url_refuses(client, monkeypatch):
    monkeypatch.setattr(settings, "supabase_url", "")
    assert client.get(f"/v1/jobs/{uuid4()}", headers=bearer()).status_code == 401


# --- happy path ------------------------------------------------------------------------


def test_upload_process_and_fetch_everything(client, pdf, fake_generation):
    lecture_id, course_id = uuid4(), uuid4()
    r = upload(client, pdf, meta=metadata(lecture_id, course_id))
    assert r.status_code == 202
    body = r.json()
    assert body["lecture_id"] == str(lecture_id) and body["status"] == "queued"

    job = client.get(f"/v1/jobs/{body['job_id']}", headers=bearer()).json()
    assert job == {
        "job_id": body["job_id"],
        "lecture_id": str(lecture_id),
        "status": "ready",
        "stage": "done",
        "progress": 1.0,
        "error": None,
        "duplicate_of": None,
    }

    notes = client.get(f"/v1/lectures/{lecture_id}/notes", headers=bearer()).json()
    assert notes["lecture"] == {
        "id": str(lecture_id),
        "suggested_title": "Heaps",
        "source_language": None,
        "output_language": "en",
        "slide_count": 2,
        "duration_sec": None,
        "estimated_minutes": 15,
    }
    assert notes["note"]["lecture_id"] == str(lecture_id)
    assert notes["note"]["content"]["sections"][0]["bullets"][0]["id"] == "s1b1"

    cards = client.get(f"/v1/lectures/{lecture_id}/flashcards", headers=bearer()).json()
    assert cards["lecture_id"] == str(lecture_id)
    assert cards["flashcards"][0]["course_id"] == str(course_id)
    quiz = client.get(f"/v1/lectures/{lecture_id}/quiz", headers=bearer()).json()
    assert [o["id"] for o in quiz["questions"][0]["options"]] == ["a", "b", "c", "d"]

    slide = client.get(f"/v1/lectures/{lecture_id}/slides/1", headers=bearer())
    assert slide.status_code == 200 and slide.headers["content-type"] == "image/png"
    assert slide.content.startswith(b"\x89PNG")
    for missing in (3, 0):
        r = client.get(f"/v1/lectures/{lecture_id}/slides/{missing}", headers=bearer())
        assert r.status_code == 404 and r.json()["error"]["code"] == "not_found"

    # the upload and the per-job work folder are cleaned up
    data = __import__("pathlib").Path(settings.data_dir)
    assert not any((data / "uploads").iterdir())
    assert not (data / "work").exists() or not any((data / "work").iterdir())


def test_other_users_get_404_for_everything(client, pdf, fake_generation):
    lecture_id = uuid4()
    job_id = upload(client, pdf, meta=metadata(lecture_id)).json()["job_id"]
    other = bearer(OTHER_USER)
    assert client.get(f"/v1/jobs/{job_id}", headers=other).status_code == 404
    for path in ("notes", "flashcards", "quiz", "slides/1"):
        assert client.get(f"/v1/lectures/{lecture_id}/{path}", headers=other).status_code == 404


def test_source_language_is_passed_and_auto_means_detect(client, pdf, fake_generation, monkeypatch):
    seen = []
    real = jobs.extract_file

    def spy(path, mime, work_dir, **kw):
        seen.append(kw["language"])
        return real(path, mime, work_dir, **kw)

    monkeypatch.setattr(jobs, "extract_file", spy)
    upload(client, pdf, meta=metadata(source_language="ro"))
    upload(client, pdf, meta=metadata(source_language="auto"))
    assert seen == ["ro", None]


# --- request errors --------------------------------------------------------------------


@pytest.mark.parametrize(
    "meta",
    [
        "{not json",
        json.dumps({"lecture_id": "nope"}),
        metadata(order_index=-1),
        metadata(title=""),
    ],
)
def test_bad_metadata_is_400(client, pdf, meta):
    r = upload(client, pdf, meta=meta)
    assert r.status_code == 400 and r.json()["error"]["code"] == "invalid_request"


def test_missing_parts_are_400(client):
    r = client.post("/v1/lectures", data={"metadata": metadata()}, headers=bearer())
    assert r.status_code == 400 and r.json()["error"]["code"] == "invalid_request"


def test_unsupported_type_is_415(client, tmp_path):
    path = tmp_path / "notes.docx"
    path.write_bytes(b"PK fake docx")
    r = upload(
        client, path, mime="application/vnd.openxmlformats-officedocument.wordprocessingml.document"
    )
    assert r.status_code == 415 and r.json()["error"]["code"] == "unsupported_file_type"


def test_too_large_is_413_and_nothing_is_kept(client, pdf, monkeypatch):
    from app.api import lectures

    monkeypatch.setattr(lectures, "DOC_LIMIT", 100)
    r = upload(client, pdf)
    assert r.status_code == 413 and r.json()["error"]["code"] == "file_too_large"
    assert not any((__import__("pathlib").Path(settings.data_dir) / "uploads").iterdir())


def test_empty_file_is_400(client, tmp_path):
    path = tmp_path / "empty.pdf"
    path.write_bytes(b"")
    assert upload(client, path).status_code == 400


def test_mime_aliases_and_octet_stream_are_recognised(client, pdf, fake_generation):
    assert upload(client, pdf, mime="application/octet-stream").status_code == 202
    from app.api.lectures import MIME_ALIASES

    assert MIME_ALIASES["audio/x-wav"] == "audio/wav"


# --- processing errors -----------------------------------------------------------------


def test_corrupt_file_fails_with_extraction_failed(client, tmp_path):
    path = tmp_path / "broken.pdf"
    path.write_bytes(b"%PDF-1.4 this is not really a pdf")
    lecture_id = uuid4()
    job_id = upload(client, path, meta=metadata(lecture_id)).json()["job_id"]
    job = client.get(f"/v1/jobs/{job_id}", headers=bearer()).json()
    assert job["status"] == "failed" and job["error"]["code"] == "extraction_failed"
    r = client.get(f"/v1/lectures/{lecture_id}/notes", headers=bearer())
    assert r.status_code == 409 and r.json()["error"]["code"] == "not_ready"


def test_generation_error_fails_with_generation_failed(client, pdf, monkeypatch):
    def boom(*a, **kw):
        raise GenerationError("Gemini free-tier quota reached; try later.")

    monkeypatch.setattr(jobs, "generate_notes", boom)
    job_id = upload(client, pdf).json()["job_id"]
    job = client.get(f"/v1/jobs/{job_id}", headers=bearer()).json()
    assert job["status"] == "failed"
    assert job["error"] == {
        "code": "generation_failed",
        "message": "Gemini free-tier quota reached; try later.",
    }


def test_quota_error_fails_with_quota_exceeded_and_retry_at(client, pdf, monkeypatch):
    """Issue #128: a used-up AI quota is its own code, with when to try again."""
    from datetime import UTC, datetime

    from app.llm import QuotaExceeded

    def boom(*a, **kw):
        raise QuotaExceeded("quota used up", retry_at=datetime(2026, 12, 6, 8, 0, tzinfo=UTC))

    monkeypatch.setattr(jobs, "generate_notes", boom)
    job_id = upload(client, pdf).json()["job_id"]
    job = client.get(f"/v1/jobs/{job_id}", headers=bearer()).json()
    assert job["status"] == "failed"
    assert job["error"] == {
        "code": "quota_exceeded",
        "message": "quota used up",
        "retry_at": "2026-12-06T08:00:00Z",
    }


def test_unexpected_crash_fails_with_internal_error(client, pdf, monkeypatch):
    monkeypatch.setattr(jobs, "generate_notes", lambda *a, **kw: 1 / 0)
    job_id = upload(client, pdf).json()["job_id"]
    assert (
        client.get(f"/v1/jobs/{job_id}", headers=bearer()).json()["error"]["code"]
        == "internal_error"
    )


def test_results_before_ready_are_409(client, monkeypatch):
    lecture_id = uuid4()
    store = store_module.get_store()
    store.save_lecture(
        LectureRecord(
            id=lecture_id,
            user_id=USER,
            course_id=uuid4(),
            title="t",
            order_index=0,
            output_language="en",
            requested_source_language="auto",
            job_id=uuid4(),
            status=JobStatus.PROCESSING,
        )
    )
    r = client.get(f"/v1/lectures/{lecture_id}/flashcards", headers=bearer())
    assert r.status_code == 409 and r.json()["error"]["code"] == "not_ready"


# --- re-upload and restart ---------------------------------------------------------------


def test_reupload_replaces_results(client, pdf, fake_generation, tmp_path):
    lecture_id = uuid4()
    upload(client, pdf, meta=metadata(lecture_id))
    first = client.get(f"/v1/lectures/{lecture_id}/notes", headers=bearer()).json()["note"]["id"]
    one_page = make_pdf(tmp_path / "v2.pdf", ["Only one slide now " * 10])
    upload(client, one_page, meta=metadata(lecture_id))
    notes = client.get(f"/v1/lectures/{lecture_id}/notes", headers=bearer()).json()
    assert notes["note"]["id"] != first and notes["lecture"]["slide_count"] == 1
    assert client.get(f"/v1/lectures/{lecture_id}/slides/2", headers=bearer()).status_code == 404


def test_stale_job_cannot_overwrite_newer_upload(tmp_path):
    store = Store(tmp_path)
    record = LectureRecord(
        id=uuid4(),
        user_id=USER,
        course_id=uuid4(),
        title="t",
        order_index=0,
        output_language="en",
        requested_source_language="auto",
        job_id=uuid4(),
        status=JobStatus.PROCESSING,
    )
    store.start_lecture(record)
    newer = record.model_copy(update={"job_id": uuid4()})
    store.start_lecture(newer)
    assert store.save_results(record, fake_note(record.id), [], []) is False
    assert store.get_note(USER, record.id) is None
    assert store.update_lecture_if_current(record) is False


def test_interrupted_jobs_are_marked_failed_on_startup(tmp_path):
    store = Store(tmp_path)
    job = jobs.new_job(uuid4(), USER, uuid4())
    job.status = JobStatus.PROCESSING
    store.save_job(job)
    record = LectureRecord(
        id=job.lecture_id,
        user_id=USER,
        course_id=uuid4(),
        title="t",
        order_index=0,
        output_language="en",
        requested_source_language="auto",
        job_id=job.job_id,
        status=JobStatus.PROCESSING,
    )
    store.save_lecture(record)
    assert jobs.recover_interrupted_jobs(store) == 1
    assert store.get_job(job.job_id).status == JobStatus.FAILED
    assert store.get_lecture(USER, job.lecture_id).error_code == "internal_error"
    assert jobs.recover_interrupted_jobs(store) == 0


def test_extraction_error_codes_pass_through(client, pdf, monkeypatch):
    def fail(*a, **kw):
        raise ExtractionError(ExtractionErrorCode.TRANSCRIPTION_FAILED, "Speech-to-text failed.")

    monkeypatch.setattr(jobs, "extract_file", fail)
    job_id = upload(client, pdf).json()["job_id"]
    assert (
        client.get(f"/v1/jobs/{job_id}", headers=bearer()).json()["error"]["code"]
        == "transcription_failed"
    )


def test_only_final_states_are_synced_to_supabase(client, pdf, fake_generation, monkeypatch):
    synced = []
    monkeypatch.setattr(
        jobs,
        "sync_in_background",
        lambda record, results, current, links=None: synced.append(
            (record.status, results is not None, current())
        ),
    )
    upload(client, pdf)
    assert synced == [(JobStatus.READY, True, True)]


# --- same content, different file (#140) ----------------------------------------------------

SLIDE_A = "A binary heap is a complete binary tree where every parent is at most its children"
SLIDE_B = "Insert appends the new key at the last leaf and sifts it up while it is smaller"
SLIDE_C = "Extract min swaps the root with the last leaf then sifts the new root down"


def test_same_content_in_another_file_is_duplicate_without_ai(client, tmp_path, fake_generation):
    course = uuid4()
    first, second = uuid4(), uuid4()
    original = make_pdf(tmp_path / "Curs 3.pdf", ["Curs 3", SLIDE_A, SLIDE_B, SLIDE_C])
    assert upload(client, original, meta=metadata(first, course)).status_code == 202
    fake_generation.clear()

    # A re-export: other bytes, a different title slide, same real slides.
    copy = make_pdf(tmp_path / "Curs 3 export.pdf", ["Lecture three", SLIDE_A, SLIDE_B, SLIDE_C])
    meta = metadata(second, course, compare_lecture_ids=[str(first), str(uuid4())])
    job_id = upload(client, copy, meta=meta).json()["job_id"]

    job = client.get(f"/v1/jobs/{job_id}", headers=bearer()).json()
    assert job["status"] == "duplicate" and job["duplicate_of"] == str(first)
    assert job["error"] is None and job["stage"] == "done"
    assert "notes" not in fake_generation  # no AI call at all
    for path in ("notes", "flashcards", "quiz"):
        r = client.get(f"/v1/lectures/{second}/{path}", headers=bearer())
        assert r.status_code == 404
    assert client.get(f"/v1/lectures/{first}/notes", headers=bearer()).status_code == 200


def test_different_lecture_is_processed_normally(client, tmp_path, fake_generation):
    course, first, second = uuid4(), uuid4(), uuid4()
    one = make_pdf(tmp_path / "one.pdf", [SLIDE_A, SLIDE_B])
    upload(client, one, meta=metadata(first, course))
    other = make_pdf(
        tmp_path / "two.pdf",
        ["Hash tables map keys to buckets with a hash function and resolve collisions", SLIDE_A],
    )
    meta = metadata(second, course, compare_lecture_ids=[str(first)])
    job = client.get(
        f"/v1/jobs/{upload(client, other, meta=meta).json()['job_id']}", headers=bearer()
    ).json()
    assert job["status"] == "ready" and job["duplicate_of"] is None


def test_without_compare_ids_nothing_is_compared(client, tmp_path, fake_generation):
    course, first, second = uuid4(), uuid4(), uuid4()
    pdf_ = make_pdf(tmp_path / "a.pdf", [SLIDE_A, SLIDE_B])
    upload(client, pdf_, meta=metadata(first, course))
    job_id = upload(client, pdf_, meta=metadata(second, course)).json()["job_id"]
    assert client.get(f"/v1/jobs/{job_id}", headers=bearer()).json()["status"] == "ready"


def test_compare_ids_limit_is_400(client, pdf):
    meta = metadata(compare_lecture_ids=[str(uuid4()) for _ in range(201)])
    assert upload(client, pdf, meta=meta).status_code == 400


def test_concept_links_are_stored_and_served_and_never_fail_the_lecture(
    client, pdf, fake_generation, monkeypatch
):
    """#173: links come from the job; a failure leaves the lecture ready with no links."""
    from app import jobs
    from app.graph import LectureGraph
    from app.graph.links import ConceptVector
    from app.models import ConceptLink, ConceptLinkType

    seen = []

    def fake_graph(extraction, note, course_id, embedder, earlier):
        seen.append(list(earlier()))
        link = ConceptLink(
            id=uuid4(),
            course_id=course_id,
            from_lecture_id=note.lecture_id,
            from_concept_id="k1",
            to_lecture_id=note.lecture_id,
            to_concept_id="k2",
            type=ConceptLinkType.RELATED,
        )
        return LectureGraph(links=[link], concepts=[ConceptVector(id="k1", term="Heap")])

    monkeypatch.setattr(jobs, "build_lecture_graph", fake_graph)
    first, course_id = uuid4(), uuid4()
    upload(client, pdf, meta=metadata(first, course_id))
    r = client.get(f"/v1/lectures/{first}/concept-links", headers=bearer())
    assert r.status_code == 200
    assert [x["type"] for x in r.json()["links"]] == ["related"]
    assert seen == [[]]  # no earlier lectures yet

    second = uuid4()
    upload(client, pdf, meta=metadata(second, course_id, order_index=1))
    assert [lid for lid, _ in seen[1]] == [first]  # earlier ready lectures of the course

    def broken(*args, **kwargs):
        raise RuntimeError("model down")

    monkeypatch.setattr(jobs, "build_lecture_graph", broken)
    third = uuid4()
    body = upload(client, pdf, meta=metadata(third, course_id)).json()
    assert client.get(f"/v1/jobs/{body['job_id']}", headers=bearer()).json()["status"] == "ready"
    r = client.get(f"/v1/lectures/{third}/concept-links", headers=bearer())
    assert r.status_code == 200 and r.json()["links"] == []


# --- pause Moodle (save AI credits) ----------------------------------------------------


class _OriginWriter:
    def __init__(self, origin=None, error=None):
        self.origin, self.error, self.asked = origin, error, []

    def lecture_origin(self, lecture_id):
        self.asked.append(lecture_id)
        if self.error:
            raise self.error
        return self.origin


def _pause(monkeypatch, writer, on=True):
    from app.api import lectures as lectures_api

    monkeypatch.setattr(settings, "pause_moodle", on)
    monkeypatch.setattr(lectures_api, "get_writer", lambda: writer)


def test_paused_moodle_lecture_waits_without_any_ai_call(client, pdf, fake_generation, monkeypatch):
    _pause(monkeypatch, _OriginWriter("moodle"))
    r = upload(client, pdf)
    assert r.status_code == 429
    error = r.json()["error"]
    assert error["code"] == "quota_exceeded"
    retry_at = datetime.fromisoformat(error["retry_at"].replace("Z", "+00:00"))
    assert retry_at > datetime.now(UTC) + timedelta(minutes=100)
    assert "notes" not in fake_generation  # nothing generated, nothing stored
    assert not list((pathlib.Path(settings.data_dir) / "uploads").glob("*"))


def test_paused_moodle_lets_folder_lectures_through(client, pdf, fake_generation, monkeypatch):
    writer = _OriginWriter("folder")
    _pause(monkeypatch, writer)
    assert upload(client, pdf).status_code == 202
    assert writer.asked


def test_paused_moodle_never_blocks_when_the_origin_is_unknown(
    client, pdf, fake_generation, monkeypatch
):
    _pause(monkeypatch, _OriginWriter(error=RuntimeError("Supabase down")))
    assert upload(client, pdf).status_code == 202
    _pause(monkeypatch, _OriginWriter(None))
    assert upload(client, pdf).status_code == 202


def test_moodle_is_processed_when_the_pause_is_off(client, pdf, fake_generation, monkeypatch):
    writer = _OriginWriter("moodle")
    _pause(monkeypatch, writer, on=False)
    assert upload(client, pdf).status_code == 202
    assert writer.asked == []
