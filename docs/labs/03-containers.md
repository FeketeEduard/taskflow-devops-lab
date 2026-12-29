# Lab 03 - Containers (OPS-103)

**Goal:** understand every line of the `Dockerfile`, build and scan the image, and run the whole stack
(API + PostgreSQL + Prometheus + Grafana) with one command.

**Why containers?** "It works on my machine" stops being an excuse: the image *is* the machine. The same
artifact runs on your laptop, in CI, in kind and in GKE. The only thing that changes between
environments is configuration (environment variables and mounted secrets).

---

## 1. The Dockerfile, line by line

Open `Dockerfile` next to this page.

| Line(s) | Why |
|---|---|
| `# syntax=docker/dockerfile:1` | Use the latest stable BuildKit syntax features. |
| `ARG PYTHON_VERSION=3.13` | One place to bump the Python version. |
| `FROM python:3.13-slim AS builder` | **Multi-stage build.** Stage 1 has pip, caches and build leftovers; none of it ships. `-slim` = Debian without compilers and docs: fewer packages -> fewer CVEs. |
| `COPY requirements.txt .` *before* `COPY app/` | **Layer caching.** Docker reuses a layer if its inputs didn't change. Dependencies change rarely, code changes constantly - copying the lock file first means a code change doesn't reinstall every package. |
| `pip install --require-hashes` | Every package must match the SHA-256 recorded in `requirements.txt`. A tampered package on PyPI, or a man-in-the-middle, fails the build. |
| `FROM python:3.13-slim AS runtime` | Stage 2 starts clean... |
| `COPY --from=builder /opt/venv /opt/venv` | ...and takes only the finished virtualenv. |
| `useradd --uid 10001 ...` + `USER 10001:10001` | **Never run as root.** If the app is compromised, the attacker is an unprivileged user. A *numeric* UID lets Kubernetes verify `runAsNonRoot`. |
| `COPY app/ ./app/` (owned by root) | The app user can read its code but not modify it. |
| `PYTHONUNBUFFERED=1` | Logs appear immediately in `docker logs`/`kubectl logs` instead of sitting in a buffer. |
| `HEALTHCHECK` | Docker/compose use it to know when the container is healthy. Kubernetes ignores it (it has probes). |
| `CMD ["uvicorn", ...]` (JSON form) | uvicorn becomes PID 1 and receives `SIGTERM` directly -> graceful shutdown. The shell form (`CMD uvicorn ...`) wraps it in `/bin/sh`, which does not forward signals: Kubernetes waits 30 s and then kills it hard, dropping requests. |

And `.dockerignore` is an **allowlist**: only `app/` and `requirements.txt` enter the build context.
Your `.env`, `.git` and `.venv` can never end up inside the image by accident.

## 2. Build, run, inspect

```bash
docker build -t taskflow:dev --build-arg APP_VERSION=dev .
docker images taskflow                       # size?
docker history taskflow:dev                  # one line per layer - which one is big?
docker run --rm -p 8000:8000 taskflow:dev    # SQLite inside the container
```

In another terminal:

```bash
curl -s localhost:8000/version
docker ps                                    # STATUS shows (healthy) after ~15 s
docker exec -it $(docker ps -q -f ancestor=taskflow:dev) id     # uid=10001 - not root
docker exec -it $(docker ps -q -f ancestor=taskflow:dev) sh -c 'touch /srv/app/x'   # Permission denied - good
```

Rebuild after changing one line in `app/main.py`: watch how fast it is (`CACHED` on the dependency layer).

## 3. Scan it like CI does

```bash
hadolint Dockerfile                                         # Dockerfile best practices
trivy image --severity HIGH,CRITICAL --ignore-unfixed taskflow:dev
trivy image --severity HIGH,CRITICAL taskflow:dev | head -40  # now including CVEs without a fix
```

Understand the output: OS packages (Debian) vs Python packages (from the venv). `--ignore-unfixed`
hides vulnerabilities with no fixed version yet - you cannot act on them, so CI only fails on the ones
you *can* fix (usually by rebuilding on a fresh base image or bumping a package).

> **Honest note:** "zero vulnerabilities" is not a state you reach once. New CVEs are published every
> day against packages that were clean yesterday. That is why `.github/workflows/security-nightly.yml`
> rebuilds and rescans `main` every night, and why Dependabot proposes base-image and package bumps.

Compare with a fat image: `docker pull python:3.13 && trivy image -q --severity HIGH,CRITICAL python:3.13 | tail -5`.

## 4. The full local stack

```bash
cp .env.example .env     # edit the two passwords (letters/digits/dashes only - they go into a URL)
make up                  # docker compose up -d --build
docker compose ps
```

| URL | What |
|---|---|
| http://localhost:8000/docs | the API |
| http://localhost:9090 | Prometheus (Status -> Targets: `taskflow` should be UP) |
| http://localhost:3000 | Grafana (admin / your password) -> Dashboards -> TaskFlow -> Service Overview |

Generate traffic and watch the dashboard move:

```bash
make load RPS=10          # Ctrl+C to stop
```

Things to notice in `docker-compose.yml`:

- Ports are bound to `127.0.0.1` - nothing is reachable from your Wi-Fi network.
- The app container runs with `read_only: true`, `cap_drop: [ALL]`, `no-new-privileges` - the same
  hardening as in Kubernetes, so problems appear on your laptop first.
- `depends_on: condition: service_healthy` - the app waits for PostgreSQL's healthcheck.
- `${POSTGRES_PASSWORD:?...}` - compose refuses to start if the variable is missing (fail fast).
- Grafana's datasource and dashboard are **provisioned** from files in `monitoring/grafana/`. Delete
  the Grafana volume and they come back exactly the same. Click-ops dashboards don't.

Stop: `make down` (keeps data) or `docker compose down -v` (deletes volumes too).

## 5. Exercises

**E1 - feel the cache.** Move `COPY app/ ./app/` *before* `COPY requirements.txt` in the builder
stage (just for the experiment), change a comment in the code, rebuild. How long did it take? Revert.

**E2 - break hardening.** Remove `USER 10001:10001`, rebuild, run `hadolint` and
`checkov -f Dockerfile`. Then run it with `docker compose up` - does it still work? (Yes - which is
exactly why you need *automated* checks: the insecure version works fine.)

**E3 - image size diet.** How big is the image? Could `python:3.13-alpine` be smaller? Try it and
explain why `psycopg[binary]` makes Alpine painful (musl vs glibc wheels). Research "distroless" and
"Chainguard" images as alternatives.

**E4 - find the PID 1 problem.** Change `CMD` to shell form, rebuild, run, then `docker stop` it and
time how long the stop takes (`time docker stop ...`). Compare with the JSON form.

## Done when

- [ ] you can explain multi-stage builds, layer caching, and why the container is not root
- [ ] Grafana shows live traffic from `make load`
- [ ] you ran Trivy and can explain fixed vs unfixed CVEs
