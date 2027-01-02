"""Request/response models. Validation happens here, before any business logic."""

from datetime import datetime

from pydantic import BaseModel, ConfigDict, Field, field_validator

# Usernames: 3-32 chars, lowercase letters, digits, dot, dash, underscore.
USERNAME_PATTERN = r"^[a-z0-9._-]{3,32}$"


def _clean_title(value: str) -> str:
    """Strip surrounding whitespace; a title with nothing left is invalid."""
    value = value.strip()
    if not value:
        raise ValueError("title cannot be only whitespace")
    return value


class UserCreate(BaseModel):
    username: str = Field(pattern=USERNAME_PATTERN)


class UserOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    username: str
    created_at: datetime


class UserWithToken(UserOut):
    api_token: str = Field(description="Shown only once. Store it somewhere safe.")


class TaskCreate(BaseModel):
    title: str = Field(min_length=1, max_length=200)
    description: str = Field(default="", max_length=5000)
    priority: int = Field(default=3, ge=1, le=5)

    @field_validator("title")
    @classmethod
    def title_not_blank(cls, value: str) -> str:
        return _clean_title(value)


class TaskUpdate(BaseModel):
    title: str | None = Field(default=None, min_length=1, max_length=200)
    description: str | None = Field(default=None, max_length=5000)
    priority: int | None = Field(default=None, ge=1, le=5)
    done: bool | None = None

    @field_validator("title")
    @classmethod
    def title_not_blank(cls, value: str | None) -> str | None:
        return None if value is None else _clean_title(value)


class TaskOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    title: str
    description: str
    priority: int
    done: bool
    created_at: datetime
    updated_at: datetime


class TaskStats(BaseModel):
    total: int
    done: int
