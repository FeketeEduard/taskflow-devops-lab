"""Logging, metrics and the HTTP middleware that ties them together.

Three pillars of observability:
  * logs    -> structured JSON on stdout (Kubernetes/Cloud Logging collect it)
  * metrics -> Prometheus counters/histograms on /metrics (Grafana graphs them)
  * traces  -> not included here; see docs/labs/06-monitoring.md "next steps"
"""

import json
import logging
import sys
import time
import uuid
from collections.abc import Awaitable, Callable
from datetime import UTC, datetime
from typing import Any

from fastapi import Request, Response
from fastapi.responses import JSONResponse
from prometheus_client import Counter, Gauge, Histogram

# ---------------------------------------------------------------- metrics
# Naming follows Prometheus conventions: <namespace>_<what>_<unit>, and
# counters end in _total. Labels are kept LOW-cardinality: we label by the
# route *template* (/api/v1/tasks/{task_id}), never the raw path
# (/api/v1/tasks/123), otherwise every task id would create a new time series.
HTTP_REQUESTS = Counter(
    "taskflow_http_requests_total",
    "HTTP requests processed",
    ["method", "route", "status"],
)
HTTP_LATENCY = Histogram(
    "taskflow_http_request_duration_seconds",
    "HTTP request latency",
    ["method", "route"],
    buckets=(0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1.0, 2.5, 5.0),
)
HTTP_IN_PROGRESS = Gauge("taskflow_http_requests_in_progress", "Requests currently being served")
TASKS_CREATED = Counter("taskflow_tasks_created_total", "Tasks created")
USERS_CREATED = Counter("taskflow_users_created_total", "Users registered")
BUILD_INFO = Gauge("taskflow_build_info", "Build information", ["version", "environment"])

# Endpoints we do not want in the request metrics or access logs
# (probes hit them every few seconds and would drown everything else).
_QUIET_PATHS = {"/healthz", "/readyz", "/metrics"}

# --------------------------------------------------------------- logging
_RESERVED = set(vars(logging.makeLogRecord({})).keys()) | {"message", "asctime", "color_message"}


class JsonFormatter(logging.Formatter):
    """One JSON object per line - easy to search in Cloud Logging / Loki."""

    def format(self, record: logging.LogRecord) -> str:
        payload: dict[str, Any] = {
            "ts": datetime.fromtimestamp(record.created, UTC).isoformat(),
            "level": record.levelname,
            "logger": record.name,
            "msg": record.getMessage(),
        }
        for key, value in vars(record).items():
            if key not in _RESERVED and not key.startswith("_"):
                payload[key] = value
        if record.exc_info:
            payload["exc"] = self.formatException(record.exc_info)
        return json.dumps(payload, default=str)


def configure_logging(level: str) -> None:
    handler = logging.StreamHandler(sys.stdout)
    handler.setFormatter(JsonFormatter())
    root = logging.getLogger()
    root.handlers[:] = [handler]
    root.setLevel(level)
    # Route uvicorn's own messages through our JSON handler too.
    for name in ("uvicorn", "uvicorn.error"):
        logging.getLogger(name).handlers.clear()
        logging.getLogger(name).propagate = True
    # uvicorn's access log is disabled (--no-access-log); ours is richer.
    logging.getLogger("uvicorn.access").disabled = True


access_log = logging.getLogger("taskflow.access")


def _route_template(request: Request) -> str:
    # After routing, FastAPI stores the matched route object in the ASGI scope.
    route = request.scope.get("route")
    return str(getattr(route, "path", "unmatched"))


SECURITY_HEADERS = {
    "X-Content-Type-Options": "nosniff",
    "X-Frame-Options": "DENY",
    "Referrer-Policy": "no-referrer",
    "Cache-Control": "no-store",
    "Content-Security-Policy": "default-src 'none'; frame-ancestors 'none'",
}
# Swagger UI loads JS/CSS from a CDN, so /docs gets a looser policy.
DOCS_CSP = (
    "default-src 'self'; script-src 'self' 'unsafe-inline' https://cdn.jsdelivr.net; "
    "style-src 'self' 'unsafe-inline' https://cdn.jsdelivr.net; img-src 'self' data: https:"
)


def make_http_middleware() -> Callable[
    [Request, Callable[[Request], Awaitable[Response]]], Awaitable[Response]
]:
    async def middleware(request: Request, call_next: Callable[[Request], Awaitable[Response]]) -> Response:
        # Reuse an incoming request id (from a load balancer) or create one,
        # so one request can be followed across services and log lines.
        request_id = request.headers.get("x-request-id") or uuid.uuid4().hex
        path = request.url.path
        quiet = path in _QUIET_PATHS
        start = time.perf_counter()
        if not quiet:
            HTTP_IN_PROGRESS.inc()
        try:
            response = await call_next(request)
        except Exception:
            access_log.exception("unhandled error", extra={"request_id": request_id, "path": path})
            response = JSONResponse({"detail": "Internal Server Error"}, status_code=500)
        finally:
            if not quiet:
                HTTP_IN_PROGRESS.dec()

        duration = time.perf_counter() - start
        response.headers["X-Request-ID"] = request_id
        for name, value in SECURITY_HEADERS.items():
            response.headers.setdefault(name, value)
        if path in ("/docs", "/redoc"):
            response.headers["Content-Security-Policy"] = DOCS_CSP

        if not quiet:
            route = _route_template(request)
            HTTP_REQUESTS.labels(request.method, route, str(response.status_code)).inc()
            HTTP_LATENCY.labels(request.method, route).observe(duration)
            access_log.info(
                "request",
                extra={
                    "request_id": request_id,
                    "method": request.method,
                    "route": route,
                    "status": response.status_code,
                    "duration_ms": round(duration * 1000, 2),
                },
            )
        return response

    return middleware
