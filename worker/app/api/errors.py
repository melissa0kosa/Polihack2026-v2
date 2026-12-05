"""Contract error format (docs/contracts.md 3.5, 3.6): {"error": {"code", "message"}}."""

from datetime import UTC, datetime

from fastapi import FastAPI, Request
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from starlette.exceptions import HTTPException as StarletteHTTPException


class ApiError(Exception):
    def __init__(self, status: int, code: str, message: str, retry_at: datetime | None = None):
        super().__init__(message)
        self.status = status
        self.code = code
        self.message = message
        self.retry_at = retry_at


def not_found(what: str = "Resource") -> ApiError:
    return ApiError(404, "not_found", f"{what} not found.")


def error_body(code: str, message: str, retry_at: datetime | None = None) -> dict:
    error = {"code": code, "message": message}
    if retry_at is not None:  # quota_exceeded only (contracts 3.6)
        error["retry_at"] = retry_at.astimezone(UTC).strftime("%Y-%m-%dT%H:%M:%SZ")
    return {"error": error}


_STATUS_CODES = {
    400: "invalid_request",
    401: "unauthorized",
    404: "not_found",
    405: "invalid_request",
    409: "not_ready",
    413: "file_too_large",
    415: "unsupported_file_type",
}


def install(app: FastAPI) -> None:
    @app.exception_handler(ApiError)
    async def _api_error(_: Request, exc: ApiError):
        return JSONResponse(error_body(exc.code, exc.message, exc.retry_at), status_code=exc.status)

    @app.exception_handler(RequestValidationError)
    async def _validation(_: Request, exc: RequestValidationError):
        first = exc.errors()[0] if exc.errors() else {}
        where = ".".join(str(p) for p in first.get("loc", ()) if p != "body")
        message = f"{where}: {first.get('msg', 'invalid')}" if where else "Invalid request."
        return JSONResponse(error_body("invalid_request", message), status_code=400)

    @app.exception_handler(StarletteHTTPException)
    async def _http(_: Request, exc: StarletteHTTPException):
        code = _STATUS_CODES.get(exc.status_code, "internal_error")
        return JSONResponse(error_body(code, str(exc.detail)), status_code=exc.status_code)

    @app.exception_handler(Exception)
    async def _unexpected(_: Request, exc: Exception):
        return JSONResponse(
            error_body("internal_error", "Unexpected worker error."), status_code=500
        )
