"""User registration and token management."""

from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy import select
from sqlalchemy.exc import IntegrityError

from app.chaos import inject_faults
from app.deps import DbSession
from app.models import User
from app.observability import USERS_CREATED
from app.schemas import UserCreate, UserOut, UserWithToken
from app.security import CurrentUser, generate_token, hash_token

router = APIRouter(prefix="/api/v1/users", tags=["users"], dependencies=[Depends(inject_faults)])


@router.post("", response_model=UserWithToken, status_code=status.HTTP_201_CREATED)
def register(payload: UserCreate, db: DbSession) -> UserWithToken:
    if db.scalar(select(User.id).where(User.username == payload.username)) is not None:
        raise HTTPException(status_code=status.HTTP_409_CONFLICT, detail="Username already taken")
    token = generate_token()
    user = User(username=payload.username, token_hash=hash_token(token))
    db.add(user)
    try:
        db.commit()
    except IntegrityError:  # two requests raced for the same username
        db.rollback()
        raise HTTPException(status_code=status.HTTP_409_CONFLICT, detail="Username already taken") from None
    db.refresh(user)
    USERS_CREATED.inc()
    return UserWithToken(id=user.id, username=user.username, created_at=user.created_at, api_token=token)


@router.get("/me", response_model=UserOut)
def me(user: CurrentUser) -> User:
    return user


@router.post("/me/token/rotate", response_model=UserWithToken)
def rotate_token(user: CurrentUser, db: DbSession) -> UserWithToken:
    """Issue a new token and immediately invalidate the old one."""
    token = generate_token()
    user.token_hash = hash_token(token)
    db.add(user)
    db.commit()
    return UserWithToken(id=user.id, username=user.username, created_at=user.created_at, api_token=token)
