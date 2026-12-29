#!/usr/bin/env bash
# Undo every chaos scenario by re-applying the desired state from git.
#
# Note the explicit `set env ... VAR-` lines: `kubectl apply` only manages the
# fields it applied itself, so env vars added imperatively with `kubectl set env`
# SURVIVE a plain apply. That is "configuration drift", and it is exactly why
# teams adopt GitOps tools (Argo CD, Flux) that continuously revert it.
set -euo pipefail
# shellcheck source=../lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib.sh"

NS="${NAMESPACE:-taskflow}"
OVERLAY="${OVERLAY:-local}"
ROOT="$(repo_root)"
require_cmd kubectl

k() { kubectl -n "$NS" "$@"; }

info "removing imperative env overrides"
k set env deployment/taskflow TASKFLOW_DATABASE_URL- TASKFLOW_DB_CONNECT_RETRIES- \
  TASKFLOW_CHAOS_ERROR_RATE- TASKFLOW_CHAOS_LATENCY_MS- >/dev/null

info "re-applying k8s/overlays/$OVERLAY"
if [[ "$OVERLAY" == "local" ]]; then
  kubectl apply -k "$ROOT/k8s/overlays/$OVERLAY" >/dev/null
else
  warn "for GKE overlays the image digest comes from CD - re-run the deploy workflow instead"
fi

k scale statefulset/postgres --replicas=1 >/dev/null
k rollout status statefulset/postgres --timeout=180s
k rollout status deployment/taskflow --timeout=180s
rm -f "$ROOT/.incident"
ok "desired state restored"
