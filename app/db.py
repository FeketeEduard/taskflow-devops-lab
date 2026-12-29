"""Database engine, session handling and schema creation."""

import logging
import time
from collections.abc import Iterator

from sqlalchemy import Engine, create_engine, text
from sqlalchemy.exc import OperationalError
from sqlalchemy.orm import DeclarativeBase, Session, sessionmaker
from sqlalchemy.pool import StaticPool

logger = logging.getLogger(__name__)

# Arbitrary but fixed number. Every replica asks PostgreSQL for this lock
# before creating tables, so two pods starting at the same moment cannot
# race each other into a "relation already exists" crash.
_SCHEMA_LOCK_ID = 7_314_159


class Base(DeclarativeBase):
    pass


def make_engine(database_url: str) -> Engine:
    if database_url.startswith("sqlite"):
        kwargs: dict[str, object] = {"connect_args": {"check_same_thread": False}}
        if database_url in ("sqlite://", "sqlite:///:memory:"):
            # In-memory SQLite lives inside one connection, so share it.
            kwargs["poolclass"] = StaticPool
        return create_engine(database_url, **kwargs)
    # pool_pre_ping drops dead connections (e.g. after a DB restart) instead
    # of handing them to a request and failing it.
    return create_engine(database_url, pool_pre_ping=True, pool_size=5, max_overflow=5)


def init_db(engine: Engine, retries: int = 10) -> None:
    """Create tables, waiting for the database to come up if needed.

    In Kubernetes the app container often starts before PostgreSQL accepts
    connections. Instead of crashing (and spamming CrashLoopBackOff) we retry
    with exponential backoff.
    """
    from app import models  # noqa: F401  (registers the tables on Base)

    delay = 1.0
    for attempt in range(1, retries + 1):
        try:
            with engine.begin() as conn:
                if conn.dialect.name == "postgresql":
                    conn.execute(text("SELECT pg_advisory_xact_lock(:id)"), {"id": _SCHEMA_LOCK_ID})
                Base.metadata.create_all(conn)
            logger.info("database ready", extra={"attempt": attempt})
            return
        except OperationalError:
            if attempt == retries:
                logger.error("database unreachable, giving up", extra={"attempt": attempt})
                raise
            logger.warning("database not ready, retrying", extra={"attempt": attempt, "sleep_s": delay})
            time.sleep(delay)
            delay = min(delay * 2, 10.0)


def make_session_factory(engine: Engine) -> sessionmaker[Session]:
    return sessionmaker(bind=engine, autoflush=False, expire_on_commit=False)


def session_scope(factory: sessionmaker[Session]) -> Iterator[Session]:
    session = factory()
    try:
        yield session
    finally:
        session.close()
