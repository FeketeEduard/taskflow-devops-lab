"""Application settings.

Every setting can be overridden with an environment variable prefixed with
``TASKFLOW_`` (for example ``TASKFLOW_DATABASE_URL``). This is the
"twelve-factor" way of configuring apps: the same container image runs in
every environment, only the environment variables change.
"""

from functools import lru_cache
from pathlib import Path
from typing import Literal

from pydantic import Field
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_prefix="TASKFLOW_", extra="ignore")

    app_name: str = "taskflow"
    environment: Literal["local", "test", "staging", "production"] = "local"
    version: str = "0.0.0-dev"
    log_level: Literal["DEBUG", "INFO", "WARNING", "ERROR"] = "INFO"

    # SQLite is fine for local hacking and unit tests; every real environment
    # uses PostgreSQL (docker compose, kind, GKE).
    database_url: str = "sqlite:///./taskflow.db"
    db_connect_retries: int = Field(default=10, ge=1, le=60)

    # Swagger UI at /docs. Handy locally, usually switched off in production.
    enable_docs: bool = True

    # --- Fault injection ("chaos") -------------------------------------
    # Used ONLY by the incident-response labs to make the service misbehave
    # on purpose so you can practise spotting it in Grafana.
    # Both are off (0) by default.
    chaos_error_rate: float = Field(default=0.0, ge=0.0, le=1.0)
    chaos_latency_ms: int = Field(default=0, ge=0, le=10_000)


# In Kubernetes, secrets are mounted as FILES, one file per setting, e.g.
#   /var/run/secrets/taskflow/taskflow_database_url
# Files are safer than environment variables: env vars leak into crash dumps,
# child processes and `kubectl describe` output much more easily.
SECRETS_DIR = Path("/var/run/secrets/taskflow")


@lru_cache
def get_settings() -> Settings:
    if SECRETS_DIR.is_dir():
        return Settings(_secrets_dir=SECRETS_DIR)
    return Settings()
