# Lab 11 - Bash and Python for operations (OPS-111)

**Goal:** read and write the kind of scripts that glue DevOps work together: safe, idempotent,
readable by the next person, and testable.

Every pattern below appears in a real file in `scripts/` - open it as you read.

---

## 1. Bash: the patterns this repo uses

### Strict mode - first line after the shebang, always

```bash
#!/usr/bin/env bash
set -euo pipefail
```

| Flag | Without it |
|---|---|
| `-e` | a failing command is ignored and the script happily continues (e.g. `cd` fails, `rm -rf *` runs in the wrong dir) |
| `-u` | a typo'd variable is silently empty: `rm -rf "$BUIDL_DIR/"` -> `rm -rf /` |
| `-o pipefail` | `pg_dump ... \| gzip > backup.gz` "succeeds" even when pg_dump failed -> an empty backup that looks fine (see `scripts/db-backup.sh`) |

`scripts/ci/check-all.sh` deliberately uses `set -uo pipefail` *without* `-e`, because it wants to run
every check and report all failures. Know the rule, then break it on purpose when you have a reason.

### Quote everything

`"$var"`, `"${array[@]}"`, `"$(command)"`. Unquoted variables are split on spaces and expanded as
globs. ShellCheck (run in CI) catches most of these - read its wiki links when it complains.

### Functions, `local`, and a shared library

`scripts/lib.sh` provides `info`, `ok`, `warn`, `die`, `require_cmd`, `confirm`, `repo_root`.
Every script sources it - consistent output and error handling with no copy-paste.

### Idempotency - safe to run twice

```bash
if kubectl -n "$NAMESPACE" get secret taskflow-db >/dev/null 2>&1; then
  ok "secret already exists"; exit 0
fi
```

(`scripts/k8s/ensure-db-secret.sh`). Same idea: `helm upgrade --install`, `kubectl apply`,
`kind get clusters | grep -qx ...`. A script you're afraid to re-run is a liability.

### Clean up with `trap`

```bash
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT          # runs on success, failure, or Ctrl+C
```

(`scripts/ci/deploy.sh` also kills its background port-forward in the trap.)

### Parameter expansion cheat sheet

```bash
${VAR:-default}        # default if unset/empty          NS="${NAMESPACE:-taskflow}"
${VAR:?message}        # exit with message if missing    "${1:?usage: $0 <namespace>}"
${URL%/}               # strip one trailing /            (smoke-test.sh)
${GAR_REPOSITORY%%/*}  # everything before the first /   (cd.yml: registry host)
${url//\{v\}/$version} # replace all occurrences         (install-tools.sh)
```

### Arrays and associative arrays

`scripts/ci/install-tools.sh` keeps a table `[tool]="version|sha256|url|path"` in an associative
array and splits it with `IFS='|' read -r ...`. `scripts/ci/check-all.sh` collects results in arrays.

### Other things to notice

- `mapfile -t lines < <(command)` - read command output into an array safely (`db-backup.sh`).
- Here-docs (`cat <<EOF ... EOF`) for multi-line output and JSON bodies (`protect-main.sh`).
- `command -v tool` to test for a tool (portable; `which` is not).
- Debug a script: `bash -x script.sh`.

## 2. Python for ops

`scripts/k8s_doctor.py` and `scripts/loadgen.py` show the patterns:

| Pattern | Why |
|---|---|
| `argparse` with `--help` | self-documenting CLI; sensible defaults |
| `subprocess.run(["kubectl", "get", "pods", "-o", "json"], capture_output=True, check=False)` | a **list** of args, never `shell=True` with string formatting (command injection - one of the lab 09 lessons) |
| `-o json` + `json.loads` | parse machine-readable output; never scrape the human tables |
| exit codes (`return 1` / `sys.exit(main())`) | so the script can gate a pipeline step |
| standard library only (`loadgen.py`) | runs anywhere Python exists, nothing to install |
| a test with a fake (`tests/scripts/test_k8s_doctor.py`) | ops code deserves tests too |

When to choose which? **Bash** for gluing commands together (< ~100 lines, little logic).
**Python** when you parse JSON, need data structures, retries, or tests.

### jq - the JSON Swiss army knife

```bash
kubectl -n taskflow get pods -o json | jq -r '.items[] | "\(.metadata.name)\t\(.status.phase)"'
kubectl -n taskflow get pods -o json | jq '[.items[].status.containerStatuses[].restartCount] | add'
kubectl -n taskflow logs deploy/taskflow | jq -r 'select(.status >= 400) | "\(.status) \(.route)"' | sort | uniq -c
gcloud container clusters list --format=json | jq -r '.[] | [.name, .location, .status] | @tsv'
terraform -chdir=terraform output -json | jq -r '.artifact_registry.value'
```

## 3. Exercises - write these yourself (put them in `scripts/exercises/`)

**S1 - `log_summary.py` (Python).** Read TaskFlow's JSON logs from stdin and print requests per status
code, the 5 slowest routes by average duration, and the error ratio.
Usage: `kubectl -n taskflow logs deploy/taskflow --since=1h | python3 scripts/exercises/log_summary.py`.
Skip lines that aren't JSON. Add a test with a few fake log lines.

**S2 - `wait-for-url.sh` (Bash).** `wait-for-url.sh <url> [timeout_seconds]` polls until the URL
returns HTTP 200 or the timeout passes; exit 0/1. Use it to replace the wait loop in
`smoke-test.sh`. Make ShellCheck happy.

**S3 - `ar-cleanup.sh` (Bash + gcloud).** List images in Artifact Registry older than N days
(`gcloud artifacts docker images list ... --format=json`), print what *would* be deleted, and only
delete with `--yes`. (Dry-run by default is a must for anything destructive.)

**S4 - `cert-days.sh` (Bash).** Print how many days until the TLS certificate of a host expires
(`openssl s_client` + `openssl x509 -enddate`), exit 1 if fewer than 14. Classic monitoring check.

**S5 - extend `k8s_doctor.py`.** Also report containers without memory limits, and pods running as
root (`securityContext.runAsNonRoot` missing). Extend its test with fake data first (TDD).

## Done when

- [ ] you can explain each `set -euo pipefail` flag with an example of the disaster it prevents
- [ ] S1 and S2 written, ShellCheck/ruff clean, S1 has a test
