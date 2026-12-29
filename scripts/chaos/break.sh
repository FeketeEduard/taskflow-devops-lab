#!/usr/bin/env bash
# Incident simulator. Breaks the running TaskFlow deployment on purpose so you
# can practise diagnosing it - the most realistic "day in the life" exercise.
#
#   scripts/chaos/break.sh            # random incident, NOT revealed (recommended)
#   scripts/chaos/break.sh list       # list scenario names
#   scripts/chaos/break.sh oom        # a specific scenario
#   scripts/chaos/break.sh reveal     # what did the random pick break?
#   scripts/chaos/fix.sh              # restore everything from git
#
# Don't read the scenarios below before playing - that's like reading the
# answers at the back of the book. Work through docs/labs/10-incident-response.md.
set -euo pipefail
# shellcheck source=../lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib.sh"

NS="${NAMESPACE:-taskflow}"
STATE_FILE="$(repo_root)/.incident"
SCENARIOS=(crashloop imagepull oom no-endpoints netpol errors latency pending db-down)
require_cmd kubectl

k() { kubectl -n "$NS" "$@"; }

scenario_crashloop()    { k set env deployment/taskflow TASKFLOW_DATABASE_URL="postgresql+psycopg://taskflow:wrong@postgress:5432/taskflow" TASKFLOW_DB_CONNECT_RETRIES=2; }
scenario_imagepull()    { k set image deployment/taskflow api=taskflow:v9.9.9-does-not-exist; }
scenario_oom()          { k set resources deployment/taskflow -c api --requests=memory=24Mi --limits=memory=24Mi; }
scenario_no_endpoints() { k patch service taskflow --type=merge -p '{"spec":{"selector":{"app.kubernetes.io/component":"apl"}}}'; }
scenario_netpol()       { k delete networkpolicy taskflow-api && k rollout restart deployment/taskflow; }
scenario_errors()       { k set env deployment/taskflow TASKFLOW_CHAOS_ERROR_RATE=0.3; }
scenario_latency()      { k set env deployment/taskflow TASKFLOW_CHAOS_LATENCY_MS=900; }
scenario_pending()      { k set resources deployment/taskflow -c api --requests=cpu=16; }
scenario_db_down()      { k scale statefulset/postgres --replicas=0; }

run() {
  local name="$1"
  local fn="scenario_${name//-/_}"
  declare -F "$fn" >/dev/null || die "unknown scenario '$name' (try: list)"
  "$fn" >/dev/null
  echo "$name" >"$STATE_FILE"
}

case "${1:-random}" in
  list)
    printf '%s\n' "${SCENARIOS[@]}"
    ;;
  reveal)
    [[ -f "$STATE_FILE" ]] && echo "Last incident: $(cat "$STATE_FILE")" || echo "No incident recorded."
    ;;
  random)
    run "${SCENARIOS[RANDOM % ${#SCENARIOS[@]}]}"
    warn "INCIDENT in namespace '$NS'. Users report problems with TaskFlow."
    echo "Your pager just went off. Investigate with kubectl, logs, Grafana - see docs/labs/10-incident-response.md"
    ;;
  *)
    run "$1"
    warn "Scenario '$1' applied in namespace '$NS'."
    ;;
esac
