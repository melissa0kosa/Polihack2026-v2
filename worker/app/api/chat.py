"""Chat with lectures: POST /v1/courses/{course_id}/chat (docs/contracts.md 3.3, #72)."""

import logging
from concurrent.futures import ThreadPoolExecutor
from concurrent.futures import TimeoutError as FutureTimeout
from typing import Annotated
from uuid import UUID

from fastapi import APIRouter, Depends

from app.api.errors import ApiError
from app.auth import current_user
from app.chat.answer import ChatRequest, ChatResponse, answer_question
from app.chat.embed import get_embedder
from app.chat.foundations import CourseGraph
from app.llm import GenerationError, QuotaExceeded
from app.store import JobStatus, get_store

log = logging.getLogger(__name__)

router = APIRouter(prefix="/v1")
CurrentUser = Annotated[UUID, Depends(current_user)]

DEADLINE_SEC = 50.0  # contract: answer within 50 s or 502 (the app waits 60 s)
_pool = ThreadPoolExecutor(max_workers=4, thread_name_prefix="chat")


@router.post("/courses/{course_id}/chat", response_model=ChatResponse)
def chat(course_id: UUID, body: ChatRequest, user_id: CurrentUser) -> ChatResponse:
    store = get_store()
    lectures = [r for r in store.course_lectures(user_id, course_id) if r.status == JobStatus.READY]
    if body.lecture_ids is not None:
        wanted = set(body.lecture_ids)
        lectures = [r for r in lectures if r.id in wanted]
    if not lectures:
        raise ApiError(404, "not_found", "No processed lectures of this course to answer from.")

    indexes = [i for r in lectures if (i := store.get_index(user_id, r.id)) is not None]
    if not indexes:
        raise ApiError(
            409, "not_ready", "These lectures are not indexed for chat yet; re-process them."
        )

    asked = {r.id for r in lectures}

    def answer() -> ChatResponse:
        # Inside the deadline: loading the course graph may fetch files after a restart.
        graph, background, notes = _course_graph(store, user_id, course_id, asked)
        return answer_question(body, indexes, get_embedder(), graph, background, notes)

    future = _pool.submit(answer)
    try:
        return future.result(timeout=DEADLINE_SEC)
    except FutureTimeout as exc:
        log.warning("Chat for course %s took longer than %ss", course_id, DEADLINE_SEC)
        raise ApiError(502, "generation_failed", "The answer took too long; try again.") from exc
    except QuotaExceeded as exc:
        log.warning("Chat for course %s: quota used up until %s", course_id, exc.retry_at)
        raise ApiError(
            502, "quota_exceeded", "The AI's limit is used up; try again later.", exc.retry_at
        ) from exc
    except GenerationError as exc:
        log.warning("Chat for course %s failed: %s", course_id, exc.message)
        raise ApiError(502, "generation_failed", "The model is unavailable; try again.") from exc


def _course_graph(store, user_id: UUID, course_id: UUID, asked: set[UUID]):
    """The course's key concepts and concept links (#313), the chat indexes of its other
    ready lectures, where the passages of foundation concepts may be, and the notes of the
    asked lectures (#335). Never fails chat: on any error the answer is written without them."""
    try:
        notes, links, background, asked_notes = [], [], [], []
        for record in store.course_lectures(user_id, course_id):
            if record.status != JobStatus.READY:
                continue
            note = store.get_note(user_id, record.id)
            graph = store.get_graph(user_id, record.id)
            if note is not None:
                notes.append(note)
                if record.id in asked:
                    asked_notes.append(note)
            if graph is not None:
                links.extend(graph.links)
            if record.id not in asked and (index := store.get_index(user_id, record.id)):
                background.append(index)
        graph = CourseGraph.build(notes, links)
        if graph.empty:
            return None, [], asked_notes
        return graph, background, asked_notes
    except Exception:  # noqa: BLE001  (the graph is an extra; chat must still answer)
        log.exception("Concept graph for course %s could not be loaded", course_id)
        return None, [], []
