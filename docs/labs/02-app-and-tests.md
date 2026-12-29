# Lab 02 - The app and its tests (OPS-102)

**Goal:** know the application well enough to operate it, and be able to write the kind of tests that
catch real bugs - including security bugs.

A platform engineer does not need to be the best Python developer on the team, but you **must** be able
to read the code you deploy, run its tests, and add a test when you find a problem. In lab 09 that is
exactly what you will do.

---

## 1. Run it

```bash
source .venv/bin/activate
make run                     # uvicorn with auto-reload, SQLite database file ./taskflow.db
```

Open http://localhost:8000/docs - FastAPI generates an interactive API page from the code. Try:

1. `POST /api/v1/users` with `{"username": "claudiu"}` -> copy the `api_token` (shown **once**)
2. Click **Authorize**, paste the token
3. `POST /api/v1/tasks` with `{"title": "Learn Kubernetes", "priority": 1}`
4. `GET /api/v1/tasks`

The same with `curl` (you will use curl a lot more than Swagger in this job):

```bash
TOKEN=$(curl -s -X POST localhost:8000/api/v1/users -H 'Content-Type: application/json' \
  -d '{"username":"curl-user"}' | jq -r .api_token)
curl -s -X POST localhost:8000/api/v1/tasks -H "Authorization: Bearer $TOKEN" \
  -H 'Content-Type: application/json' -d '{"title":"from curl"}' | jq
curl -s localhost:8000/api/v1/tasks -H "Authorization: Bearer $TOKEN" | jq
curl -s localhost:8000/metrics | grep taskflow_ | head
```

Watch the terminal running `make run`: every request is one **JSON log line**. Why JSON? Because in
production nobody reads logs with their eyes - Cloud Logging, Loki or Elasticsearch parse them, and you
search with queries like `jsonPayload.status>=500 AND jsonPayload.route="/api/v1/tasks"`.

## 2. Read the code (30 minutes, worth it)

| File | What to notice |
|---|---|
| `app/config.py` | All settings come from `TASKFLOW_*` environment variables (twelve-factor config). Secrets can also come from **files** in `/var/run/secrets/taskflow` - that's how Kubernetes mounts them. Invalid values (e.g. `environment=prod`) are rejected at startup. |
| `app/main.py` | `create_app()` = application factory. Tests build a fresh app per test with an in-memory DB. |
| `app/db.py` | `init_db()` retries with exponential backoff (the DB may start after the app in Kubernetes) and takes a PostgreSQL advisory lock so two pods can't race creating tables. |
| `app/security.py` | Tokens are random (`secrets`, not `random`), only their SHA-256 hash is stored. |
| `app/routers/tasks.py` | **Every** query filters by `owner_id == user.id`. Someone else's task -> 404, not 403 (don't confirm it exists). |
| `app/routers/health.py` | Liveness (`/healthz`) does NOT touch the DB; readiness (`/readyz`) does. Lab 05 explains why that matters. |
| `app/observability.py` | Metrics labelled by route **template** (`/api/v1/tasks/{task_id}`), never the raw path - otherwise every task id creates a new time series and Prometheus runs out of memory ("cardinality explosion"). |
| `app/chaos.py` | Fault injection for the incident labs; off by default. |

## 3. Run the tests

```bash
make test           # = pytest --cov
pytest -q tests/security        # just one folder
pytest -k rotate -v             # tests whose name contains "rotate"
pytest --lf                     # only the tests that failed last time
```

### The test pyramid in this repo

```
            /\        smoke tests      scripts/smoke-test.sh - against a RUNNING deployment, after every deploy
           /  \       load tests       load/k6-smoke.js      - is it fast enough? (thresholds = pass/fail)
          /----\      integration      tests/integration/    - real PostgreSQL (CI service container)
         /      \     API + security   tests/api, tests/security - the app through HTTP, attacker scenarios
        /--------\    unit             tests/unit, tests/scripts - one function, no I/O, milliseconds
```

Lots of fast tests at the bottom, a few slow, broad ones at the top. All of them run in CI.

### Anatomy of a good test

Open `tests/security/test_access_control.py`:

```python
def test_user_cannot_read_another_users_task(client, bob, alice_task):
    response = client.get(f"/api/v1/tasks/{alice_task['id']}", headers=bob)  # Act
    assert response.status_code == 404  # Assert
```

- **Arrange / Act / Assert** - the fixtures (`client`, `bob`, `alice_task`) did the arranging.
- The **name** says the rule being protected. When it fails in CI at 2 AM, the name alone tells you
  what broke.
- It tests from the **attacker's point of view**. Happy-path tests ("Alice can read her task") never
  catch authorization bugs. You need the negative case.

### Fixtures (`tests/conftest.py`)

A fixture is setup code that pytest injects by parameter name. `client` builds a fresh app with an
empty in-memory database *for every test*, so tests can run in any order. `make_user` is a **factory
fixture** - it returns a function, because some tests need several users.

### Parametrize: one test, many inputs

```python
@pytest.mark.parametrize("payload", [{}, {"title": ""}, {"title": "x" * 201}, ...])
def test_invalid_task_payloads_are_rejected(client, alice, payload):
    assert client.post("/api/v1/tasks", json=payload, headers=alice).status_code == 422
```

Validation rules, auth headers, bad config values - anything with a list of "these must all fail".

### Fakes: testing code that talks to the outside world

`tests/scripts/test_k8s_doctor.py` tests an ops script that normally calls `kubectl`. The test
replaces that call with canned JSON (`monkeypatch.setattr(doctor, "kubectl_json", fake)`), so the logic
is tested without a cluster. Same trick for anything that calls an API, a cloud SDK, or the clock.

### Coverage

`pyproject.toml` sets `fail_under = 90`: CI fails if less than 90% of `app/` lines run during tests.
Coverage tells you what is **not** tested; it does not prove that what *is* executed is checked
properly. 100% coverage with weak asserts is still weak. Lab 09 has a branch that passes CI because a
developer *deleted* a test - coverage barely moved.

## 4. Integration tests against real PostgreSQL

SQLite is great for speed but it is not what runs in production. Some bugs only show up on the real
database (types, constraints, concurrency):

```bash
cp .env.example .env              # once
docker compose up -d postgres
export TASKFLOW_TEST_DATABASE_URL="postgresql+psycopg://taskflow:$(grep POSTGRES_PASSWORD .env | cut -d= -f2)@localhost:5432/taskflow"
pytest -q                          # the whole suite now runs on PostgreSQL, including tests/integration
unset TASKFLOW_TEST_DATABASE_URL
```

`test_concurrent_schema_creation_is_safe` starts 4 "pods" at once to prove the advisory lock works.
In CI the `integration` job does exactly this with a PostgreSQL **service container**.

## 5. Exercises

**E1 - write a test first (TDD).** Requirement: "a task title cannot be only whitespace". Write
`test_whitespace_title_is_rejected` in `tests/api/test_tasks.py`, run it, watch it fail (red). Then fix
`app/schemas.py` (hint: a pydantic `field_validator` that strips and checks), run again (green).

**E2 - a security test.** Write a test proving that `PATCH /api/v1/tasks/{id}` cannot change the
`owner_id` even if the attacker sends it in the body. (Then read `TaskUpdate` to see why it already
holds.)

**E3 - break it on purpose.** In `_get_owned_task` remove `Task.owner_id == user.id`. Run
`pytest tests/security`. Which tests catch it? Undo the change.

**E4 - a new endpoint, properly.** Add `GET /api/v1/tasks/stats` returning
`{"total": n, "done": m}` for the current user. Write the happy-path test **and** the "Bob does not
see Alice's numbers" test. Run `make ci` before committing.

## Done when

- [ ] you can create a user and a task with curl
- [ ] the full suite passes on SQLite and on PostgreSQL
- [ ] E1 and E3 done; you can explain fixtures, parametrize and fakes in your own words
