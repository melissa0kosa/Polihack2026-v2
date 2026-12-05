"""Supabase access-token verification (docs/contracts.md 3.1, #27 point 7).

Hosted Supabase projects sign tokens with an asymmetric key (ES256); the public keys are
served at <SUPABASE_URL>/auth/v1/.well-known/jwks.json. The algorithm is taken from the
JWKS key, never from the token. HS256 with SUPABASE_JWT_SECRET is accepted only when that
secret is configured (local `supabase start` stack).
"""

import functools
import logging
from uuid import UUID

import jwt
from fastapi import Header

from app.api.errors import ApiError
from app.config import settings

log = logging.getLogger(__name__)

ASYMMETRIC_ALGORITHMS = ["ES256", "RS256"]
AUDIENCE = "authenticated"
LEEWAY_SECONDS = 30


def _unauthorized(message: str = "Missing or invalid access token.") -> ApiError:
    return ApiError(401, "unauthorized", message)


@functools.cache
def _jwks_client(url: str) -> jwt.PyJWKClient:
    # Caches the key set for 5 min; an unknown `kid` triggers one refetch (key rotation).
    return jwt.PyJWKClient(url, cache_jwk_set=True, lifespan=300, timeout=10)


def _issuer() -> str:
    return settings.supabase_url.rstrip("/") + "/auth/v1"


def verify_token(token: str) -> UUID:
    """Returns the user id (`sub`). Raises ApiError(401) for any invalid token."""
    if not settings.supabase_url:
        log.error("SUPABASE_URL is not set; cannot verify tokens")
        raise _unauthorized("The worker is not configured for authentication.")
    try:
        header = jwt.get_unverified_header(token)
    except jwt.PyJWTError as exc:
        raise _unauthorized() from exc

    options = {"require": ["exp", "sub", "aud", "iss"]}
    common = {"audience": AUDIENCE, "issuer": _issuer(), "leeway": LEEWAY_SECONDS}
    try:
        if header.get("alg") == "HS256":
            if not settings.supabase_jwt_secret:
                raise _unauthorized()
            claims = jwt.decode(
                token, settings.supabase_jwt_secret, algorithms=["HS256"], options=options, **common
            )
        else:
            client = _jwks_client(_issuer() + "/.well-known/jwks.json")
            signing_key = client.get_signing_key_from_jwt(token)
            algorithm = signing_key.algorithm_name
            if algorithm not in ASYMMETRIC_ALGORITHMS:
                raise _unauthorized()
            claims = jwt.decode(
                token, signing_key.key, algorithms=[algorithm], options=options, **common
            )
    except jwt.ExpiredSignatureError as exc:
        raise _unauthorized("The access token has expired.") from exc
    except jwt.PyJWKClientConnectionError as exc:
        log.warning("Could not fetch the Supabase JWKS: %s", exc)
        raise _unauthorized("Could not verify the access token right now.") from exc
    except jwt.PyJWTError as exc:
        raise _unauthorized() from exc

    try:
        return UUID(str(claims["sub"]))
    except ValueError as exc:
        raise _unauthorized() from exc


def current_user(authorization: str | None = Header(default=None)) -> UUID:
    """FastAPI dependency: `Authorization: Bearer <token>` -> user id."""
    if not authorization:
        raise _unauthorized()
    scheme, _, token = authorization.partition(" ")
    if scheme.lower() != "bearer" or not token.strip():
        raise _unauthorized()
    return verify_token(token.strip())
