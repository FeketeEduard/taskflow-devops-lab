"""Configuration must reject dangerous or nonsensical values at startup."""

from pathlib import Path

import pytest
from pydantic import ValidationError

from app.config import Settings


def test_defaults_are_safe() -> None:
    settings = Settings()
    assert settings.chaos_error_rate == 0
    assert settings.chaos_latency_ms == 0


def test_settings_read_from_environment(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("TASKFLOW_ENVIRONMENT", "staging")
    monkeypatch.setenv("TASKFLOW_VERSION", "1.2.3")
    settings = Settings()
    assert settings.environment == "staging"
    assert settings.version == "1.2.3"


@pytest.mark.parametrize(
    ("field", "bad_value"),
    [
        ("chaos_error_rate", 1.5),
        ("chaos_error_rate", -0.1),
        ("chaos_latency_ms", -1),
        ("environment", "prod"),  # typo of "production" must not slip through
        ("log_level", "VERBOSE"),
    ],
)
def test_invalid_settings_are_rejected(field: str, bad_value: object) -> None:
    with pytest.raises(ValidationError):
        Settings(**{field: bad_value})


def test_secrets_can_be_read_from_mounted_files(tmp_path: Path) -> None:
    """Kubernetes mounts a Secret as a directory with one file per key."""
    (tmp_path / "taskflow_database_url").write_text("postgresql+psycopg://u:p@db:5432/taskflow")
    settings = Settings(_secrets_dir=tmp_path)
    assert settings.database_url == "postgresql+psycopg://u:p@db:5432/taskflow"
