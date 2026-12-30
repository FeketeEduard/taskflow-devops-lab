"""Security headers, error handling and fault-injection guard rails."""

from fastapi.testclient import TestClient

from app.config import Settings
from app.main import create_app


def test_security_headers_are_set(client: TestClient) -> None:
    headers = client.get("/").headers
    assert headers["X-Content-Type-Options"] == "nosniff"
    assert headers["X-Frame-Options"] == "DENY"
    assert "default-src 'none'" in headers["Content-Security-Policy"]
    assert headers["Cache-Control"] == "no-store"


def test_request_id_is_generated_and_propagated(client: TestClient) -> None:
    assert len(client.get("/").headers["X-Request-ID"]) == 32
    assert client.get("/", headers={"X-Request-ID": "trace-me"}).headers["X-Request-ID"] == "trace-me"


def test_docs_can_be_disabled_for_production() -> None:
    app = create_app(Settings(database_url="sqlite://", enable_docs=False, log_level="WARNING"))
    with TestClient(app) as c:
        assert c.get("/docs").status_code == 404
        assert c.get("/openapi.json").status_code == 404


def test_docs_page_gets_its_own_csp(client: TestClient) -> None:
    response = client.get("/docs")
    assert response.status_code == 200
    # Parse the policy into {directive: [sources]} and pin it exactly.
    # A substring check would also pass for "cdn.jsdelivr.net.evil.example",
    # and would not notice if someone loosened the policy (e.g. added "*").
    header = response.headers["Content-Security-Policy"]
    policy = {name: sources for name, *sources in (d.split() for d in header.split(";"))}
    assert policy == {
        "default-src": ["'self'"],
        "script-src": ["'self'", "'unsafe-inline'", "https://cdn.jsdelivr.net"],
        "style-src": ["'self'", "'unsafe-inline'", "https://cdn.jsdelivr.net"],
        "img-src": ["'self'", "data:", "https:"],
    }


def test_unhandled_errors_do_not_leak_details(client: TestClient) -> None:
    app = client.app

    @app.get("/boom")  # type: ignore[attr-defined, untyped-decorator]
    def boom() -> None:
        raise RuntimeError("database password is hunter2")

    response = client.get("/boom")
    assert response.status_code == 500
    assert "hunter2" not in response.text


def test_chaos_error_injection_only_affects_api_routes() -> None:
    app = create_app(Settings(database_url="sqlite://", chaos_error_rate=1.0, log_level="WARNING"))
    with TestClient(app) as c:
        assert c.get("/healthz").status_code == 200  # probes keep working
        assert c.post("/api/v1/users", json={"username": "zed"}).status_code == 503


def test_chaos_latency_injection() -> None:
    import time

    app = create_app(Settings(database_url="sqlite://", chaos_latency_ms=200, log_level="WARNING"))
    with TestClient(app) as c:
        start = time.perf_counter()
        c.post("/api/v1/users", json={"username": "slow"})
        assert time.perf_counter() - start >= 0.2
