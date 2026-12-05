import logging
from contextlib import asynccontextmanager

from fastapi import FastAPI

from app.api import errors
from app.api.chat import router as chat_router
from app.api.health import router as health_router
from app.api.lectures import router as lectures_router
from app.api.plan import router as plan_router
from app.jobs import recover_interrupted_jobs
from app.store import get_store

log = logging.getLogger(__name__)


@asynccontextmanager
async def lifespan(_: FastAPI):
    interrupted = recover_interrupted_jobs(get_store())
    if interrupted:
        log.warning("Marked %d interrupted job(s) as failed", interrupted)
    yield


app = FastAPI(title="Sparq Worker", version="0.2.0", lifespan=lifespan)
errors.install(app)
app.include_router(health_router)
app.include_router(lectures_router)
app.include_router(chat_router)
app.include_router(plan_router)
