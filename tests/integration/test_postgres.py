"""Integration tests against a real PostgreSQL.

Unit/API tests use SQLite because it is instant. But SQLite is not what runs
in production, and some bugs only appear on the real database (types,
constraints, concurrency). These tests run in the CI job "integration",
which starts a PostgreSQL service container. Locally:

    docker compose up -d postgres
    TASKFLOW_TEST_DATABASE_URL=postgresql+psycopg://taskflow:taskflow@localhost:5432/taskflow \
        pytest -m integration
"""

import os
from concurrent.futures import ThreadPoolExecutor

import pytest
from fastapi.testclient import TestClient

from app.db import init_db, make_engine

pytestmark = [
    pytest.mark.integration,
    pytest.mark.skipif(
        not os.environ.get("TASKFLOW_TEST_DATABASE_URL", "").startswith("postgresql"),
        reason="TASKFLOW_TEST_DATABASE_URL is not a PostgreSQL URL",
    ),
]


def test_full_task_lifecycle_on_postgres(client: TestClient, alice: dict[str, str]) -> None:
    created = client.post("/api/v1/tasks", json={"title": "on postgres", "priority": 2}, headers=alice)
    assert created.status_code == 201
    task_id = created.json()["id"]
    assert client.patch(f"/api/v1/tasks/{task_id}", json={"done": True}, headers=alice).json()["done"]
    assert client.delete(f"/api/v1/tasks/{task_id}", headers=alice).status_code == 204


def test_unique_username_enforced_by_database(client: TestClient) -> None:
    assert client.post("/api/v1/users", json={"username": "unique"}).status_code == 201
    assert client.post("/api/v1/users", json={"username": "unique"}).status_code == 409


def test_concurrent_schema_creation_is_safe(client: TestClient) -> None:
    """Simulates several pods starting at once: the advisory lock must serialize them."""
    url = os.environ["TASKFLOW_TEST_DATABASE_URL"]
    engines = [make_engine(url) for _ in range(4)]
    with ThreadPoolExecutor(max_workers=4) as pool:
        list(pool.map(lambda e: init_db(e, retries=3), engines))
    for engine in engines:
        engine.dispose()


def test_readiness_on_postgres(client: TestClient) -> None:
    assert client.get("/readyz").json() == {"status": "ready", "database": "up"}
