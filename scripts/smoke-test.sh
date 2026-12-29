#!/usr/bin/env bash
# Smoke test: a handful of fast end-to-end checks against a RUNNING deployment.
# Answers one question - "is the thing we just deployed basically alive?"
# Used after every deploy (CI container test, CD staging/prod) and by hand:
#
#   scripts/smoke-test.sh http://localhost:8000
#
# Exit code 0 = all good, 1 = something failed (the pipeline then rolls back).
set -euo pipefail

BASE_URL="${1:-http://localhost:8000}"
BASE_URL="${BASE_URL%/}"
RETRIES="${SMOKE_RETRIES:-30}"
failures=0

pass() { printf '  \033[32mPASS\033[0m %s\n' "$1"; }
fail() { printf '  \033[31mFAIL\033[0m %s\n' "$1"; failures=$((failures + 1)); }

# check <description> <expected-status> <curl args...>
check() {
  local desc="$1" expected="$2" status
  shift 2
  status="$(curl -s -o /tmp/smoke-body.$$ -w '%{http_code}' --max-time 5 "$@" || true)"
  if [[ "$status" == "$expected" ]]; then pass "$desc ($status)"; else fail "$desc (expected $expected, got $status)"; fi
}

echo "Smoke testing $BASE_URL"

# Wait until the service answers at all (a fresh deploy may still be starting).
for ((i = 1; i <= RETRIES; i++)); do
  curl -sf --max-time 2 "$BASE_URL/healthz" >/dev/null && break
  ((i == RETRIES)) && { fail "service did not become healthy after $RETRIES attempts"; exit 1; }
  sleep 2
done

check "liveness  /healthz" 200 "$BASE_URL/healthz"
check "readiness /readyz (database reachable)" 200 "$BASE_URL/readyz"
check "metrics   /metrics" 200 "$BASE_URL/metrics"
check "auth required without token" 401 "$BASE_URL/api/v1/tasks"

# A real user journey: register -> create task -> read it back -> delete it.
user="smoke-$(date +%s)-$RANDOM"
token="$(curl -sf --max-time 5 -X POST "$BASE_URL/api/v1/users" \
  -H 'Content-Type: application/json' -d "{\"username\":\"$user\"}" | jq -r '.api_token' || true)"
if [[ -z "$token" || "$token" == "null" ]]; then
  fail "register user"
else
  pass "register user"
  auth=(-H "Authorization: Bearer $token" -H 'Content-Type: application/json')
  task_id="$(curl -sf --max-time 5 -X POST "$BASE_URL/api/v1/tasks" "${auth[@]}" \
    -d '{"title":"smoke test","priority":1}' | jq -r '.id' || true)"
  if [[ "$task_id" =~ ^[0-9]+$ ]]; then
    pass "create task (id $task_id)"
    check "read task back" 200 "${auth[@]}" "$BASE_URL/api/v1/tasks/$task_id"
    check "delete task" 204 -X DELETE "${auth[@]}" "$BASE_URL/api/v1/tasks/$task_id"
  else
    fail "create task"
  fi
fi

rm -f /tmp/smoke-body.$$
echo "Version: $(curl -s --max-time 5 "$BASE_URL/version" || echo unknown)"
if ((failures)); then
  echo "$failures check(s) failed"
  exit 1
fi
echo "All smoke checks passed"
