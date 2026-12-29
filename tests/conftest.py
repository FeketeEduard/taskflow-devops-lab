"""Shared test fixtures.

A fixture is a reusable piece of setup. pytest injects it into any test
that names it as a parameter. Fixtures here build a brand-new app with an
empty in-memory database for EVERY test, so tests never depend on each
other (test isolation).
"""

import os
from collections.abc import Callable, Iterator

import pytest
from fastapi.testclient import TestClient

from app.config import Settings
from app.main import create_app


def _database_url() -> str:
    # Integration runs (CI job "integration") point this at a real PostgreSQL.
    return os.environ.get("TASKFLOW_TEST_DATABASE_URL", "sqlite://")


@pytest.fixture
def settings() -> Settings:
    return Settings(environment="test", database_url=_database_url(), log_level="WARNING")


@pytest.fixture
def client(settings: Settings) -> Iterator[TestClient]:
    app = create_app(settings)
    # Using TestClient as a context manager runs the app's startup/shutdown.
    with TestClient(app) as test_client:
        yield test_client
    if settings.database_url != "sqlite://":
        # Leave the shared PostgreSQL clean for the next test.
        from app.db import Base

        Base.metadata.drop_all(app.state.engine)


@pytest.fixture
def make_user(client: TestClient) -> Callable[[str], dict[str, str]]:
    """Factory fixture: call it to register a user and get auth headers back."""

    def _make(username: str) -> dict[str, str]:
        response = client.post("/api/v1/users", json={"username": username})
        assert response.status_code == 201, response.text
        return {"Authorization": f"Bearer {response.json()['api_token']}"}

    return _make


@pytest.fixture
def alice(make_user: Callable[[str], dict[str, str]]) -> dict[str, str]:
    return make_user("alice")


@pytest.fixture
def bob(make_user: Callable[[str], dict[str, str]]) -> dict[str, str]:
    return make_user("bob")


@pytest.fixture
def alice_task(client: TestClient, alice: dict[str, str]) -> dict[str, object]:
    response = client.post("/api/v1/tasks", json={"title": "Alice's secret plan"}, headers=alice)
    assert response.status_code == 201
    return dict(response.json())
