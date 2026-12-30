# syntax=docker/dockerfile:1
#
# Multi-stage build:
#   stage 1 "builder" installs dependencies (needs pip, caches, etc.)
#   stage 2 "runtime" copies ONLY the finished virtualenv + our code
# Result: a smaller image with fewer packages -> fewer CVEs for Trivy to find.

ARG PYTHON_VERSION=3.13

# ---------------------------------------------------------------- builder
FROM python:${PYTHON_VERSION}-slim AS builder

ENV PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1

WORKDIR /build
# Copy only the lock file first: Docker caches this layer, so editing app
# code does not trigger a full dependency reinstall on every build.
COPY requirements.txt .
# --require-hashes: refuse any package whose checksum differs from the lock
# file (protects against a tampered package on PyPI or a MITM).
RUN python -m venv /opt/venv \
    && /opt/venv/bin/pip install --require-hashes -r requirements.txt \
    && /opt/venv/bin/pip uninstall --yes pip

# ---------------------------------------------------------------- runtime
FROM python:${PYTHON_VERSION}-slim AS runtime

ARG APP_VERSION=0.0.0-dev
LABEL org.opencontainers.image.title="taskflow" \
      org.opencontainers.image.description="TaskFlow API - DevOps training app" \
      org.opencontainers.image.version="${APP_VERSION}"

ENV PATH="/opt/venv/bin:${PATH}" \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    TASKFLOW_VERSION="${APP_VERSION}"

# A dedicated, unprivileged user with a fixed UID. Kubernetes'
# runAsNonRoot check needs a numeric UID, and a fixed one makes file
# permissions predictable across environments.
# The app never runs pip: removing it removes the libraries it bundles
# (urllib3, msgpack, setuptools) and their CVEs, and one tool an attacker could use.
RUN python -m pip uninstall --yes pip \
    && groupadd --system --gid 10001 app \
    && useradd --system --uid 10001 --gid app --no-create-home --shell /usr/sbin/nologin app

WORKDIR /srv
COPY --from=builder /opt/venv /opt/venv
# Code is owned by root and read-only for the app user: even if the app is
# compromised, it cannot rewrite its own code.
COPY app/ ./app/

USER 10001:10001
EXPOSE 8000

# Docker/compose use this; Kubernetes ignores it and uses its own probes.
HEALTHCHECK --interval=15s --timeout=3s --start-period=10s --retries=3 \
    CMD ["python", "-c", "import urllib.request,sys; sys.exit(0 if urllib.request.urlopen('http://127.0.0.1:8000/healthz', timeout=2).status == 200 else 1)"]

# Exec form (JSON array) so uvicorn is PID 1 and receives SIGTERM directly
# -> graceful shutdown when Kubernetes stops the pod.
CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000", "--no-access-log", "--timeout-graceful-shutdown", "20"]
