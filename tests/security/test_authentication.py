"""Security tests for authentication and token handling."""

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import select

from app.models import User


@pytest.mark.parametrize(
    "header",
    [
        "Bearer tf_this-token-does-not-exist",
        "Bearer not-even-our-format",
        "Basic YWxpY2U6cGFzc3dvcmQ=",
        "Bearer ",
        "tf_missing-scheme",
    ],
)
def test_bad_tokens_are_rejected(client: TestClient, alice: dict[str, str], header: str) -> None:
    response = client.get("/api/v1/tasks", headers={"Authorization": header})
    assert response.status_code == 401
    assert response.headers["WWW-Authenticate"] == "Bearer"


def test_tokens_are_stored_hashed(client: TestClient) -> None:
    token = client.post("/api/v1/users", json={"username": "erin"}).json()["api_token"]
    with client.app.state.session_factory() as db:  # type: ignore[attr-defined]
        stored = db.scalar(select(User).where(User.username == "erin"))
    assert stored is not None
    assert token not in stored.token_hash  # the raw token must never be in the database
