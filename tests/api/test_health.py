"""The ops endpoints that Kubernetes and Prometheus depend on."""

from fastapi.testclient import TestClient


def test_liveness(client: TestClient) -> None:
    response = client.get("/healthz")
    assert response.status_code == 200
    assert response.json() == {"status": "ok"}


def test_readiness_checks_database(client: TestClient) -> None:
    response = client.get("/readyz")
    assert response.status_code == 200
    assert response.json()["database"] == "up"


def test_readiness_fails_when_database_is_down(client: TestClient) -> None:
    # Simulate an outage by pointing the app at a database file that cannot exist,
    # then put the real engine back so the fixture can clean up.
    from app.db import make_engine

    state = client.app.state  # type: ignore[attr-defined]
    real_engine = state.engine
    state.engine = make_engine("sqlite:////nonexistent-dir/x.db")
    try:
        response = client.get("/readyz")
    finally:
        state.engine = real_engine
    assert response.status_code == 503
    assert response.json()["database"] == "down"


def test_version_endpoint(client: TestClient) -> None:
    body = client.get("/version").json()
    assert body["service"] == "taskflow"
    assert body["environment"] == "test"


def test_root(client: TestClient) -> None:
    assert client.get("/").json()["docs"] == "/docs"


def test_metrics_exposes_our_counters(client: TestClient, alice: dict[str, str]) -> None:
    client.post("/api/v1/tasks", json={"title": "count me"}, headers=alice)
    text = client.get("/metrics").text
    assert "taskflow_http_requests_total" in text
    assert "taskflow_http_request_duration_seconds_bucket" in text
    assert "taskflow_tasks_created_total" in text


def test_metrics_use_route_templates_not_raw_paths(client: TestClient, alice: dict[str, str]) -> None:
    """High-cardinality labels can take down Prometheus - make sure ids never leak into labels."""
    created = client.post("/api/v1/tasks", json={"title": "x"}, headers=alice).json()
    client.get(f"/api/v1/tasks/{created['id']}", headers=alice)
    text = client.get("/metrics").text
    assert 'route="/api/v1/tasks/{task_id}"' in text
    assert f'route="/api/v1/tasks/{created["id"]}"' not in text


def test_unknown_paths_are_grouped_as_unmatched(client: TestClient) -> None:
    client.get("/wp-admin.php")
    assert 'route="unmatched"' in client.get("/metrics").text
