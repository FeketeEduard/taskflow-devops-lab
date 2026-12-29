"""Health, readiness, version and metrics endpoints.

Kubernetes uses two different probes, and mixing them up is a classic mistake:
  * liveness  (/healthz): "is the process stuck?"  -> failing = restart the pod
  * readiness (/readyz):  "can it serve traffic?"  -> failing = stop sending traffic
The liveness check must NOT depend on the database: if PostgreSQL goes down,
restarting every app pod would not fix anything and only makes things worse.
"""

from fastapi import APIRouter, Request, Response
from fastapi.responses import JSONResponse
from prometheus_client import CONTENT_TYPE_LATEST, generate_latest
from sqlalchemy import text

router = APIRouter(tags=["ops"])


@router.get("/healthz")
def healthz() -> dict[str, str]:
    return {"status": "ok"}


@router.get("/readyz", response_model=None)
def readyz(request: Request) -> JSONResponse | dict[str, str]:
    try:
        with request.app.state.engine.connect() as conn:
            conn.execute(text("SELECT 1"))
    except Exception:
        return JSONResponse({"status": "unavailable", "database": "down"}, status_code=503)
    return {"status": "ready", "database": "up"}


@router.get("/version")
def version(request: Request) -> dict[str, str]:
    settings = request.app.state.settings
    return {"service": settings.app_name, "version": settings.version, "environment": settings.environment}


@router.get("/metrics", include_in_schema=False)
def metrics() -> Response:
    return Response(generate_latest(), media_type=CONTENT_TYPE_LATEST)
