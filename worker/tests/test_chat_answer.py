"""Chat answers and the chat endpoint (contracts 3.3, issue #72)."""

from types import SimpleNamespace
from uuid import uuid4

import pytest
from pydantic import ValidationError

from app.chat import answer as answer_module
from app.chat.answer import (
    ChatMessage,
    ChatRequest,
    DraftAnswer,
    DraftCitation,
    Rerank,
    Rewrite,
    answer_question,
)
from app.chat.index import build_index
from app.llm import GenerationError, Task
from app.store import JobStatus, LectureRecord, get_store
from tests.test_api import bearer, client, fake_note  # noqa: F401  (client is a fixture)
from tests.test_chat_index import recording, slides

OS = uuid4()


def os_index(lecture_id=OS):
    return build_index(
        recording(
            (0, 30, "Today we talk about deadlocks between processes."),
            (31.2, 74.0, "If you break any one of these four conditions, deadlock is impossible."),
            (
                74.0,
                112.5,
                "We give every resource a number and always request in increasing order.",
            ),
        ),
        lecture_id,
        "OS lecture 5",
        None,
    )


class FakeLLM:
    """Replaces llm.generate: answers per task from a script, records the requests."""

    def __init__(self, **by_task):
        self.by_task = {Task(k): v for k, v in by_task.items()}
        self.requests = []

    def __call__(self, request, *, gate=None, **_kw):
        self.requests.append(request)
        item = self.by_task[request.task]
        if callable(item):
            item = item(request)
        if isinstance(item, Exception):
            raise item
        if gate is not None:
            assert gate(item) is None or request.task == Task.CHAT_ANSWER
        return SimpleNamespace(output=item, model="gemini-test")

    def tasks(self):
        return [r.task for r in self.requests]


@pytest.fixture
def fake_llm(monkeypatch):
    def install(**by_task):
        fake = FakeLLM(**by_task)
        monkeypatch.setattr(answer_module.llm, "generate", fake)
        return fake

    return install


def ask(*texts, lecture_ids=None, language="en"):
    roles = ["user", "assistant"]
    messages = [ChatMessage(role=roles[i % 2], content=t) for i, t in enumerate(texts)]
    return ChatRequest(messages=messages, lecture_ids=lecture_ids, output_language=language)


# --- request validation --------------------------------------------------------------------


def test_request_rules_follow_the_contract():
    with pytest.raises(ValidationError):
        ChatRequest(messages=[])
    with pytest.raises(ValidationError, match="last message"):
        ChatRequest(
            messages=[{"role": "user", "content": "q"}, {"role": "assistant", "content": "a"}]
        )
    with pytest.raises(ValidationError):
        ChatRequest(messages=[{"role": "user", "content": "x" * 4001}])
    with pytest.raises(ValidationError):
        ChatRequest(messages=[{"role": "user", "content": "q"}] * 13)
    assert ChatRequest(messages=[{"role": "user", "content": "q"}]).output_language == "en"


# --- answering ---------------------------------------------------------------------------


def test_small_scope_reads_everything_and_returns_verified_citations(fake_llm):
    index = os_index()
    draft = DraftAnswer(
        grounded=True,
        answer="Breaking one condition prevents deadlock [2]. Resources are numbered [3].",
        citations=[
            DraftCitation(source=2, quote="break any one of these four conditions"),
            DraftCitation(source=3, quote="request in increasing order"),
        ],
    )
    fake = fake_llm(chat_answer=draft)
    out = answer_question(ask("How does prevention work?"), [index], None)

    assert fake.tasks() == [Task.CHAT_ANSWER]  # first question: no rewrite; small: no rerank
    prompt = fake.requests[0].content[0].text
    assert all(c.text in prompt for c in index.chunks)  # the whole lecture was read
    assert not any(c.id in prompt for c in index.chunks)  # no internal ids to echo back
    assert out.grounded and out.model == "gemini-test"
    assert out.answer == "Breaking one condition prevents deadlock [1]. Resources are numbered [2]."
    assert [c.start_sec for c in out.citations] == [31.2, 74.0]
    assert all(c.lecture_id == OS and c.slide is None for c in out.citations)


def test_invalid_citations_are_dropped_and_markers_renumbered(fake_llm):
    index = os_index()
    draft = DraftAnswer(
        grounded=True,
        answer="Made up [1], real [2], unknown source [9], again real [2]. `a[1]` stays.",
        citations=[
            DraftCitation(source=1, quote="not in the lecture at all"),
            DraftCitation(source=2, quote="DEADLOCK is impossible…"),
            DraftCitation(source=9, quote="deadlocks"),
        ],
    )
    fake_llm(chat_answer=draft)
    out = answer_question(ask("q"), [index], None)
    assert out.answer == "Made up, real [1], unknown source, again real [1]. `a[1]` stays."
    assert len(out.citations) == 1 and out.citations[0].quote == "DEADLOCK is impossible…"


def test_ungrounded_answers_have_no_citations_or_markers(fake_llm):
    draft = DraftAnswer(grounded=False, answer="Not covered [1].", citations=[])
    fake_llm(chat_answer=draft)
    out = answer_question(ask("What is a B-tree?"), [os_index()], None)
    assert out == answer_module.ChatResponse(
        answer="Not covered.", citations=[], grounded=False, model="gemini-test"
    )


def test_grounded_answer_without_any_valid_citation_is_never_shown(fake_llm):
    draft = DraftAnswer(grounded=True, answer="Confident claim [1].", citations=[])
    fake_llm(chat_answer=draft)
    out = answer_question(ask("q", language="ro-RO"), [os_index()], None)
    assert not out.grounded and out.citations == []
    assert out.answer.startswith("Nu am găsit")  # in the requested language


def test_gate_escalates_grounded_answers_without_valid_citations():
    index = os_index()
    gate = answer_module._answer_gate(dict(enumerate(index.chunks, start=1)))
    assert gate(DraftAnswer(grounded=True, answer="x [1]", citations=[])) is not None
    assert gate(DraftAnswer(grounded=False, answer="not covered", citations=[])) is None
    good = DraftCitation(source=1, quote="deadlocks between processes")
    assert gate(DraftAnswer(grounded=True, answer="x [1]", citations=[good])) is None


def test_long_quotes_are_shortened_to_the_contract_limit(fake_llm):
    words = " ".join(f"word{i}" for i in range(80))
    index = build_index(slides((words, "")), uuid4(), "T", None)
    draft = DraftAnswer(
        grounded=True,
        answer="Words [1].",
        citations=[DraftCitation(source=1, quote=words)],
    )
    fake_llm(chat_answer=draft)
    out = answer_question(ask("q"), [index], None)
    assert len(out.citations[0].quote) <= 200 and out.citations[0].quote.endswith("…")
    assert out.citations[0].slide == 1


def test_follow_ups_are_rewritten_and_large_courses_are_searched_and_reranked(
    fake_llm, monkeypatch
):
    monkeypatch.setattr(answer_module, "SMALL_SCOPE_CHARS", 10)  # force search mode
    index = os_index()
    target = index.chunks[1]

    def rerank(request):
        listing = request.content[0].text
        assert target.id not in listing
        number = next(
            int(line.split(":")[0].removeprefix("Source "))
            for line in listing.splitlines()
            if line.startswith("Source ") and target.label in line
        )
        return Rerank(sources=[99, number, number])  # out of range and duplicates ignored

    def answer(request):
        sources = request.content[0].text
        assert target.text in sources and '<source n="1">' in sources
        assert "Earlier conversation" in request.content[1].text
        assert "deadlock prevention work" in request.content[-1].text
        return DraftAnswer(
            grounded=True,
            answer="By breaking a condition [1].",
            citations=[DraftCitation(source=1, quote="four conditions")],
        )

    fake = fake_llm(
        chat_rewrite=Rewrite(
            question="How does deadlock prevention work?",
            search_queries=["deadlock prevention", "four conditions", "deadlocks increasing order"],
        ),
        chat_rerank=rerank,
        chat_answer=answer,
    )
    monkeypatch.setattr(answer_module, "CONTEXT_CHUNKS", 1)
    out = answer_question(
        ask("What is deadlock?", "A cycle of waiting.", "And prevention?"), [index], None
    )
    assert fake.tasks() == [Task.CHAT_REWRITE, Task.CHAT_RERANK, Task.CHAT_ANSWER]
    assert "And prevention?" in fake.requests[0].content[0].text
    assert out.grounded and len(out.citations) == 1


def test_helper_failures_fall_back_instead_of_failing(fake_llm, monkeypatch):
    monkeypatch.setattr(answer_module, "SMALL_SCOPE_CHARS", 10)
    monkeypatch.setattr(answer_module, "CONTEXT_CHUNKS", 1)
    index = os_index()
    fake = fake_llm(
        chat_rewrite=GenerationError("down"),
        chat_rerank=GenerationError("down"),
        chat_answer=DraftAnswer(grounded=False, answer="Not covered.", citations=[]),
    )
    out = answer_question(ask("q1", "a1", "deadlocks increasing order"), [index], None)
    assert fake.tasks() == [Task.CHAT_REWRITE, Task.CHAT_RERANK, Task.CHAT_ANSWER]
    # The raw question was searched; the best keyword hit was used despite no rerank.
    assert "increasing order" in fake.requests[-1].content[0].text
    assert out.answer == "Not covered."


def test_no_matching_chunks_answers_not_covered_without_a_model_call(fake_llm, monkeypatch):
    monkeypatch.setattr(answer_module, "SMALL_SCOPE_CHARS", 10)
    fake = fake_llm()
    out = answer_question(ask("zzz qqq"), [os_index()], None)
    assert fake.requests == [] and not out.grounded and out.citations == []


def test_answer_model_failure_raises():
    with pytest.MonkeyPatch.context() as mp:
        mp.setattr(answer_module.llm, "generate", FakeLLM(chat_answer=GenerationError("down")))
        with pytest.raises(GenerationError):
            answer_question(ask("q"), [os_index()], None)


# --- endpoint ----------------------------------------------------------------------------


def add_lecture(user, course, *, status=JobStatus.READY, index=True, order=0):
    store = get_store()
    record = LectureRecord(
        id=uuid4(),
        user_id=user,
        course_id=course,
        title="OS lecture 5",
        order_index=order,
        output_language="en",
        requested_source_language="auto",
        job_id=uuid4(),
        status=JobStatus.PROCESSING,
    )
    store.start_lecture(record)
    if status == JobStatus.READY:
        record.status = JobStatus.READY
        store.save_results(
            record, fake_note(record.id), [], [], index=os_index(record.id) if index else None
        )
    return record


def test_chat_endpoint_answers_in_contract_shape(client, fake_llm):  # noqa: F811
    from tests.test_api import USER

    course = uuid4()
    lecture = add_lecture(USER, course)

    def answer(request):
        return DraftAnswer(
            grounded=True,
            answer="Deadlocks are covered [1].",
            citations=[DraftCitation(source=1, quote="deadlocks between processes")],
        )

    fake_llm(chat_answer=answer)
    body = {"messages": [{"role": "user", "content": "What is this lecture about?"}]}
    r = client.post(f"/v1/courses/{course}/chat", json=body, headers=bearer())
    assert r.status_code == 200, r.text
    data = r.json()
    assert set(data) == {"answer", "citations", "grounded", "model", "builds_on"}
    assert data["builds_on"] == []  # no concept links: no foundations
    assert data["grounded"] and data["citations"][0]["lecture_id"] == str(lecture.id)
    assert data["citations"][0]["start_sec"] == 0


def test_chat_endpoint_errors(client, fake_llm, monkeypatch):  # noqa: F811
    from app.api import chat as chat_api
    from tests.test_api import OTHER_USER, USER

    course = uuid4()
    url = f"/v1/courses/{course}/chat"
    body = {"messages": [{"role": "user", "content": "q"}]}

    assert client.post(url, json=body).status_code == 401
    bad = client.post(url, json={"messages": []}, headers=bearer())
    assert bad.status_code == 400 and bad.json()["error"]["code"] == "invalid_request"

    # Nothing ready: 404. Another user's lecture doesn't count.
    add_lecture(OTHER_USER, course)
    add_lecture(USER, course, status=JobStatus.PROCESSING)
    r = client.post(url, json=body, headers=bearer())
    assert r.status_code == 404 and r.json()["error"]["code"] == "not_found"

    # Ready but processed before chat existed: 409.
    old = add_lecture(USER, course, index=False)
    r = client.post(url, json=body, headers=bearer())
    assert r.status_code == 409 and r.json()["error"]["code"] == "not_ready"

    # lecture_ids narrows the scope; a lecture deleted in the app is simply not sent.
    fresh = add_lecture(USER, course, order=1)
    only_old = {**body, "lecture_ids": [str(old.id)]}
    assert client.post(url, json=only_old, headers=bearer()).status_code == 409
    assert (
        client.post(url, json={**body, "lecture_ids": [str(uuid4())]}, headers=bearer()).status_code
        == 404
    )

    seen = {}
    real_answer = chat_api.answer_question

    def spy(chat, indexes, embedder, *graph):
        seen["lectures"] = {i.lecture_id for i in indexes}
        return real_answer(chat, indexes, embedder, *graph)

    monkeypatch.setattr(chat_api, "answer_question", spy)
    fake_llm(chat_answer=DraftAnswer(grounded=False, answer="Not covered.", citations=[]))
    r = client.post(url, json={**body, "lecture_ids": [str(fresh.id)]}, headers=bearer())
    assert r.status_code == 200 and seen["lectures"] == {fresh.id}

    # Model down after retries: 502.
    fake_llm(chat_answer=GenerationError("overloaded"))
    r = client.post(url, json=body, headers=bearer())
    assert r.status_code == 502 and r.json()["error"]["code"] == "generation_failed"
    assert "retry_at" not in r.json()["error"]

    # Quota used up (#128): 502 quota_exceeded with retry_at.
    from datetime import UTC, datetime

    from app.llm import QuotaExceeded

    reset = datetime(2026, 12, 6, 8, 0, tzinfo=UTC)
    fake_llm(chat_answer=QuotaExceeded("daily quota", retry_at=reset))
    r = client.post(url, json=body, headers=bearer())
    assert r.status_code == 502
    assert r.json()["error"]["code"] == "quota_exceeded"
    assert r.json()["error"]["retry_at"] == "2026-12-06T08:00:00Z"

    # Too slow: 502 instead of hanging past the app's 60 s.
    monkeypatch.setattr(chat_api, "DEADLINE_SEC", 0.05)
    import time

    fake_llm(
        chat_answer=lambda _r: (
            time.sleep(0.5) or DraftAnswer(grounded=False, answer="x", citations=[])
        )
    )
    r = client.post(url, json=body, headers=bearer())
    assert r.status_code == 502 and "too long" in r.json()["error"]["message"]


def test_combined_markers_are_split_and_renumbered(fake_llm):
    draft = DraftAnswer(
        grounded=True,
        answer="Prevention breaks a condition [3, 2, 9]. Numbering [2,3] and [3].",
        citations=[
            DraftCitation(source=2, quote="break any one of these four conditions"),
            DraftCitation(source=3, quote="increasing order"),
        ],
    )
    fake_llm(chat_answer=draft)
    out = answer_question(ask("q"), [os_index()], None)
    assert out.answer == "Prevention breaks a condition [1][2]. Numbering [2][1] and [1]."
    assert [c.start_sec for c in out.citations] == [74.0, 31.2]
