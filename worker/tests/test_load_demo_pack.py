"""Loading the committed demo pack into the worker store, then serving it (issue #23)."""

import importlib.util
from pathlib import Path
from uuid import UUID, uuid4

import pytest

from app.chat import answer as answer_module
from app.chat.answer import DraftAnswer, DraftCitation
from app.store import JobStatus, get_store
from tests.test_api import USER, bearer, client  # noqa: F401  (client is a fixture)

REPO = Path(__file__).resolve().parents[2]
PACK = REPO / "demo" / "pack"

spec = importlib.util.spec_from_file_location(
    "load_demo_pack", REPO / "worker" / "scripts" / "load_demo_pack.py"
)
loader = importlib.util.module_from_spec(spec)
spec.loader.exec_module(loader)

pytestmark = pytest.mark.skipif(
    not (PACK / "manifest.json").is_file(), reason="no demo pack committed"
)


def test_loaded_pack_is_served_like_processed_lectures(client, monkeypatch):  # noqa: F811
    manifest = loader.read(PACK / "manifest.json")
    assert loader.main(["--user", str(USER)]) == 0
    assert loader.main(["--user", str(USER)]) == 0  # idempotent

    store = get_store()
    for row in manifest["lectures"]:
        record = store.get_lecture(USER, UUID(row["id"]))
        assert record.status == JobStatus.READY and record.course_id == UUID(row["course_id"])
        assert store.get_index(USER, record.id) is not None
        notes = client.get(f"/v1/lectures/{row['id']}/notes", headers=bearer())
        assert notes.status_code == 200
        assert client.get(f"/v1/lectures/{row['id']}/quiz", headers=bearer()).status_code == 200
        if row["slide_count"] and (PACK / "lectures" / row["id"] / "slides").is_dir():
            slide = client.get(f"/v1/lectures/{row['id']}/slides/1", headers=bearer())
            assert slide.status_code == 200
    # The pack's own files are untouched (slides are copied, not moved).
    assert all((PACK / "lectures" / r["id"] / "notes.json").is_file() for r in manifest["lectures"])

    # Chat over the loaded OS lecture (model replaced by a fake that cites source 1).
    os_row = next(r for r in manifest["lectures"] if r["duration_sec"])
    seen = {}

    def fake_generate(request, *, gate=None, **_kw):
        seen["prompt"] = request.content[0].text
        first = seen["prompt"].split('<source n="1">\n')[1].split("\n")[1]
        draft = DraftAnswer(
            grounded=True, answer="See [1].", citations=[DraftCitation(source=1, quote=first[:60])]
        )
        return type("R", (), {"output": draft, "model": "fake"})()

    monkeypatch.setattr(answer_module.llm, "generate", fake_generate)
    r = client.post(
        f"/v1/courses/{os_row['course_id']}/chat",
        json={
            "messages": [{"role": "user", "content": "What are deadlocks?"}],
            "lecture_ids": [os_row["id"]],
        },
        headers=bearer(),
    )
    assert r.status_code == 200, r.text
    citation = r.json()["citations"][0]
    assert citation["lecture_id"] == os_row["id"] and citation["start_sec"] is not None

    # Other users don't see the demo lectures.
    other = {"Authorization": bearer(uuid4())["Authorization"]}
    assert client.get(f"/v1/lectures/{os_row['id']}/notes", headers=other).status_code == 404


def test_missing_pack_or_bad_user_fails_cleanly(tmp_path, capsys):
    assert loader.main(["--user", str(uuid4()), "--demo-dir", str(tmp_path)]) == 1
    assert "No demo pack" in capsys.readouterr().err
    with pytest.raises(SystemExit):
        loader.main(["--user", "not-a-uuid"])
