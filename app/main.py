"""Application factory.

``create_app()`` builds a fresh app from a Settings object. Tests call it
with their own settings (in-memory database), production uses the module
level ``app`` that uvicorn imports: ``uvicorn app.main:app``.
"""

from collections.abc import AsyncIterator
from contextlib import asynccontextmanager

from fastapi import FastAPI

from app.config import Settings, get_settings
from app.db import init_db, make_engine, make_session_factory
from app.observability import BUILD_INFO, configure_logging, make_http_middleware
from app.routers import health, tasks, users


def create_app(settings: Settings | None = None) -> FastAPI:
    settings = settings or get_settings()
    configure_logging(settings.log_level)

    engine = make_engine(settings.database_url)

    @asynccontextmanager
    async def lifespan(app: FastAPI) -> AsyncIterator[None]:
        init_db(engine, retries=settings.db_connect_retries)
        BUILD_INFO.labels(settings.version, settings.environment).set(1)
        yield
        engine.dispose()

    app = FastAPI(
        title="TaskFlow API",
        version=settings.version,
        lifespan=lifespan,
        docs_url="/docs" if settings.enable_docs else None,
        redoc_url=None,
        openapi_url="/openapi.json" if settings.enable_docs else None,
    )
    app.state.settings = settings
    app.state.engine = engine
    app.state.session_factory = make_session_factory(engine)

    app.middleware("http")(make_http_middleware())
    app.include_router(health.router)
    app.include_router(users.router)
    app.include_router(tasks.router)

    @app.get("/", tags=["ops"])
    def root() -> dict[str, str]:
        return {"service": settings.app_name, "version": settings.version, "docs": "/docs"}

    return app


app = create_app()
