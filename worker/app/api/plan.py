"""Study-plan advice: POST /v1/plan/advice (docs/contracts.md 3.3, #174)."""

import logging
from concurrent.futures import ThreadPoolExecutor
from concurrent.futures import TimeoutError as FutureTimeout
from typing import Annotated
from uuid import UUID

from fastapi import APIRouter, Depends

from app.api.errors import ApiError
from app.auth import current_user
from app.llm import GenerationError, QuotaExceeded
from app.plan.advice import AdviceRequest, AdviceResponse, advise

log = logging.getLogger(__name__)

router = APIRouter(prefix="/v1")
CurrentUser = Annotated[UUID, Depends(current_user)]

DEADLINE_SEC = 20.0  # contract: answer within 20 s (the app waits 30 s)
_pool = ThreadPoolExecutor(max_workers=2, thread_name_prefix="plan-advice")


@router.post("/plan/advice", response_model=AdviceResponse)
def plan_advice(body: AdviceRequest, user_id: CurrentUser) -> AdviceResponse:
    future = _pool.submit(advise, body)
    try:
        return future.result(timeout=DEADLINE_SEC)
    except FutureTimeout as exc:
        log.warning("Plan advice for course %s took longer than %ss", body.course_id, DEADLINE_SEC)
        raise ApiError(502, "generation_failed", "The advice took too long; try again.") from exc
    except QuotaExceeded as exc:
        log.warning("Plan advice: quota used up until %s", exc.retry_at)
        raise ApiError(
            502, "quota_exceeded", "The AI's limit is used up; try again later.", exc.retry_at
        ) from exc
    except GenerationError as exc:
        log.warning("Plan advice for course %s failed: %s", body.course_id, exc.message)
        raise ApiError(502, "generation_failed", "The model is unavailable; try again.") from exc
