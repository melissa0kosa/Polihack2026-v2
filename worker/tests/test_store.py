"""Store file writes on Windows (issue #99)."""

import os
from types import SimpleNamespace
from uuid import uuid4

import pytest

from app import jobs, store
from app.jobs import Stage

_real_replace = store._replace  # before any test patches it


def test_replace_retries_while_the_target_is_locked(tmp_path, monkeypatch):
    real_replace = os.replace
    calls = []

    def locked_twice(src, dst):
        calls.append(dst)
        if len(calls) <= 2:
            raise PermissionError(5, "Access is denied")
        real_replace(src, dst)

    monkeypatch.setattr(store.os, "replace", locked_twice)
    sleeps = []
    monkeypatch.setattr(store, "_replace", lambda s, d: _real_replace(s, d, sleeps.append))
    target = tmp_path / "job.json"
    store._write_json(target, {"stage": "saving"})
    assert store._read_json(target) == {"stage": "saving"}
    assert len(calls) == 3 and sleeps == [0.05, 0.05]
    assert list(tmp_path.glob("*.tmp")) == []


def test_replace_gives_up_after_the_waits_and_cleans_up(tmp_path, monkeypatch):
    def always_locked(src, dst):
        raise PermissionError(5, "Access is denied")

    monkeypatch.setattr(store.os, "replace", always_locked)
    monkeypatch.setattr(store, "_replace", lambda s, d: _real_replace(s, d, lambda w: None))
    with pytest.raises(PermissionError):
        store._write_json(tmp_path / "job.json", {"a": 1})
    assert list(tmp_path.iterdir()) == []  # temp file removed, nothing half-written


def test_other_errors_are_not_retried(tmp_path):
    sleeps = []
    with pytest.raises(FileNotFoundError):
        _real_replace(str(tmp_path / "missing.tmp"), tmp_path / "x.json", sleeps.append)
    assert sleeps == []


class FlakyStore:
    def save_job(self, job):
        raise PermissionError(5, "Access is denied")


def runner_with(store_):
    runner = jobs.JobRunner.__new__(jobs.JobRunner)
    runner.store = store_
    return runner


def test_a_progress_update_that_cannot_be_saved_does_not_fail_the_job():
    job = SimpleNamespace(job_id=uuid4(), stage=None, progress=0, status=None, updated_at=None)
    runner_with(FlakyStore())._stage(job, Stage.GENERATING_NOTES)
    assert job.stage == Stage.GENERATING_NOTES  # kept in memory; the next save carries it


def test_the_final_state_must_be_saved():
    job = SimpleNamespace(job_id=uuid4(), stage=None, progress=0, status=None, updated_at=None)
    with pytest.raises(PermissionError):
        runner_with(FlakyStore())._stage(job, Stage.DONE)
