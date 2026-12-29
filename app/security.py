"""API token handling and the "who is calling?" dependency."""

import hashlib
import secrets
import time
from typing import Annotated

from fastapi import Depends, HTTPException, status
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.deps import get_db
from app.models import User

# Not a secret, just a recognisable prefix (like GitHub's "ghp_"). Scanners
# flag it as a possible password: a false positive, suppressed explicitly.
TOKEN_PREFIX = "tf_"  # noqa: S105  # nosec B105
_bearer = HTTPBearer(auto_error=False)

# Every request hashed the token and hit the DB to find the user. Cache
# token-hash -> user id for 5 minutes to take load off PostgreSQL.
_TOKEN_CACHE: dict[str, tuple[int, float]] = {}
_TOKEN_CACHE_TTL_S = 300.0


def generate_token() -> str:
    # secrets (not random!) uses the OS cryptographic RNG.
    return TOKEN_PREFIX + secrets.token_urlsafe(32)


def hash_token(token: str) -> str:
    return hashlib.sha256(token.encode("utf-8")).hexdigest()


def _unauthorized() -> HTTPException:
    return HTTPException(
        status_code=status.HTTP_401_UNAUTHORIZED,
        detail="Invalid or missing API token",
        headers={"WWW-Authenticate": "Bearer"},
    )


def get_current_user(
    credentials: Annotated[HTTPAuthorizationCredentials | None, Depends(_bearer)],
    db: Annotated[Session, Depends(get_db)],
) -> User:
    if credentials is None or not credentials.credentials.startswith(TOKEN_PREFIX):
        raise _unauthorized()
    token_hash = hash_token(credentials.credentials)
    cached = _TOKEN_CACHE.get(token_hash)
    user: User | None
    if cached is not None and time.monotonic() - cached[1] < _TOKEN_CACHE_TTL_S:
        user = db.get(User, cached[0])
    else:
        user = db.scalar(select(User).where(User.token_hash == token_hash))
        if user is not None:
            _TOKEN_CACHE[token_hash] = (user.id, time.monotonic())
    if user is None:
        raise _unauthorized()
    return user


CurrentUser = Annotated[User, Depends(get_current_user)]
