"""Fault injection ("chaos") used ONLY by the incident-response labs.

Implemented as a FastAPI dependency on the /api routers, so it runs AFTER
routing: injected failures are recorded in the metrics under the real route
(e.g. /api/v1/tasks), exactly like a genuine bug would be.
Both knobs default to 0 (off), see app/config.py.
"""

import asyncio
import random

from fastapi import HTTPException, Request, status


async def inject_faults(request: Request) -> None:
    settings = request.app.state.settings
    if settings.chaos_latency_ms:
        await asyncio.sleep(settings.chaos_latency_ms / 1000)
    # Not a security-sensitive use of randomness, so `random` is fine here.
    if settings.chaos_error_rate and random.random() < settings.chaos_error_rate:  # noqa: S311  # nosec B311
        raise HTTPException(status_code=status.HTTP_503_SERVICE_UNAVAILABLE, detail="chaos: injected failure")
