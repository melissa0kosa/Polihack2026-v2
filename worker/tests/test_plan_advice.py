"""Study-plan advice: POST /v1/plan/advice (contracts 3.3, issue #174)."""

from datetime import UTC, datetime
from uuid import uuid4

import pytest

from app.llm import GenerationError, QuotaExceeded, Task
from app.plan import advice as advice_module
from app.plan.advice import (
    AdviceRequest,
    DraftAdvice,
    DraftCourseWeight,
    DraftWeight,
    advise,
)
from tests.test_api import bearer, client  # noqa: F401  (client is a fixture)

COURSE = uuid4()
OTHER_COURSE = uuid4()
HEAPS = uuid4()
GRAPHS = uuid4()


def summary(**overrides) -> dict:
    body = {
        "course_id": str(COURSE),
        "goal": "exam",
        "days_left": 12,
        "output_language": "en",
        "pace": 1.4,
        "weekday_done_rate": {"mon": 0.2, "tue": 0.9, "sun": None},
        "preferences": {"session_minutes": 45, "task_order": "course_order", "mix": "balanced"},
        "lectures": [
            {
                "lecture_id": str(HEAPS),
                "title": "Curs 4: Heaps",
                "learned": True,
                "quiz_score": 0.5,
                "avg_lapses": 2.3,
                "planned_minutes": 90,
            },
            {
                "lecture_id": str(GRAPHS),
                "title": "Curs 5: Graphs",
                "learned": False,
                "quiz_score": None,
                "avg_lapses": None,
                "planned_minutes": 60,
            },
        ],
    }
    body.update(overrides)
    return body


class FakeLLM:
    def __init__(self, result):
        self.result = result
        self.requests = []

    def __call__(self, request, **kwargs):
        self.requests.append(request)
        if isinstance(self.result, Exception):
            raise self.result
        return type("R", (), {"output": self.result})()


@pytest.fixture
def fake_llm(monkeypatch):
    def install(result):
        fake = FakeLLM(result)
        monkeypatch.setattr(advice_module.llm, "generate", fake)
        return fake

    return install


def test_weights_are_checked_clamped_and_unique(fake_llm):
    fake = fake_llm(
        DraftAdvice(
            weights=[
                DraftWeight(id=str(HEAPS), factor=3.0),  # clamped to 2.0
                DraftWeight(id=str(HEAPS), factor=0.7),  # repeated: first wins
                DraftWeight(id=str(GRAPHS), factor=0.1),  # clamped to 0.5
                DraftWeight(id=str(uuid4()), factor=1.5),  # unknown: dropped
                DraftWeight(id="Curs 4: Heaps", factor=1.5),  # not an id: dropped
            ],
            course_weights=[DraftCourseWeight(id=str(COURSE), factor=1.3)],
            advice_text="  You're behind on Heaps,\n so it gets two extra reviews. ",
        )
    )
    out = advise(AdviceRequest.model_validate(summary()))

    assert [(w.lecture_id, w.factor) for w in out.weights] == [(HEAPS, 2.0), (GRAPHS, 0.5)]
    assert out.course_weights == []  # nothing overlaps: no course weights
    assert out.advice_text == "You're behind on Heaps, so it gets two extra reviews."

    request = fake.requests[0]
    assert request.task == Task.PLAN_ADVICE
    prompt = request.content[0].text
    assert "Curs 4: Heaps" in prompt and str(HEAPS) in prompt
    assert "'en'" in prompt


def test_course_weights_only_for_known_courses_when_exams_overlap(fake_llm):
    other = {
        "course_id": str(OTHER_COURSE),
        "course_title": "Operating Systems",
        "exam_date": "2026-12-18",
        "remaining_minutes": 420,
        "avg_quiz_score": 0.8,
    }
    fake_llm(
        DraftAdvice(
            weights=[],
            course_weights=[
                DraftCourseWeight(id=str(OTHER_COURSE), factor=0.8),
                DraftCourseWeight(id=str(COURSE), factor=1.4),
                DraftCourseWeight(id=str(uuid4()), factor=2.0),
            ],
            advice_text="Algorithms is closer and weaker, so it gets most of the time.",
        )
    )
    out = advise(AdviceRequest.model_validate(summary(other_exams=[other])))
    assert [(w.course_id, w.factor) for w in out.course_weights] == [
        (OTHER_COURSE, 0.8),
        (COURSE, 1.4),
    ]


def test_long_advice_is_cut_at_a_sentence(fake_llm):
    first = "Heaps needs more work, so it gets extra quiz sessions this week."
    fake_llm(DraftAdvice(weights=[], course_weights=[], advice_text=f"{first} " + "x" * 400))
    out = advise(AdviceRequest.model_validate(summary()))
    assert out.advice_text == first
    assert len(out.advice_text) <= 300


def test_request_rules_follow_the_contract():
    with pytest.raises(ValueError):
        AdviceRequest.model_validate(summary(lectures=[]))
    with pytest.raises(ValueError):
        AdviceRequest.model_validate(summary(goal="cram"))
    with pytest.raises(ValueError):
        AdviceRequest.model_validate(summary(weekday_done_rate={"someday": 0.5}))
    minimal = AdviceRequest.model_validate(
        {"course_id": str(COURSE), "goal": "keep_up", "lectures": summary()["lectures"]}
    )
    assert minimal.days_left is None and minimal.other_exams == []


def test_endpoint_answers_in_contract_shape(client, fake_llm):  # noqa: F811
    fake_llm(
        DraftAdvice(
            weights=[DraftWeight(id=str(HEAPS), factor=1.5)],
            course_weights=[],
            advice_text="You're behind on Heaps, so two sessions moved to the weekend.",
        )
    )
    r = client.post("/v1/plan/advice", json=summary(), headers=bearer())
    assert r.status_code == 200, r.text
    data = r.json()
    assert set(data) == {"weights", "course_weights", "advice_text"}
    assert data["weights"] == [{"lecture_id": str(HEAPS), "factor": 1.5}]


def test_endpoint_errors(client, fake_llm):  # noqa: F811
    url = "/v1/plan/advice"
    assert client.post(url, json=summary()).status_code == 401
    bad = client.post(url, json=summary(lectures=[]), headers=bearer())
    assert bad.status_code == 400 and bad.json()["error"]["code"] == "invalid_request"

    fake_llm(GenerationError("overloaded"))
    r = client.post(url, json=summary(), headers=bearer())
    assert r.status_code == 502 and r.json()["error"]["code"] == "generation_failed"

    retry_at = datetime(2026, 12, 8, 8, tzinfo=UTC)
    fake_llm(QuotaExceeded("daily quota", retry_at))
    r = client.post(url, json=summary(), headers=bearer())
    assert r.status_code == 502
    error = r.json()["error"]
    assert error["code"] == "quota_exceeded" and error["retry_at"] == "2026-12-08T08:00:00Z"
