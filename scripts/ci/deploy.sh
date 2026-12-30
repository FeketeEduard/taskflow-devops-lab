#!/usr/bin/env bash
# Deploy one environment and prove it works - or roll back.
#
#   scripts/ci/deploy.sh <overlay> <namespace> <image>
#   scripts/ci/deploy.sh staging taskflow-staging europe-west1-docker.pkg.dev/p/taskflow/taskflow@sha256:abc...
#   scripts/ci/deploy.sh local   taskflow         taskflow:local        # works on kind too
#
# Steps: pin image -> ensure secret -> diff -> apply -> wait for rollout ->
#        smoke test through a port-forward -> on ANY failure: kubectl rollout undo
set -euo pipefail
# shellcheck source=../lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib.sh"

OVERLAY="${1:?usage: $0 <overlay> <namespace> <image>}"
NS="${2:?namespace missing}"
IMAGE="${3:?image missing}"
ROOT="$(repo_root)"
PORT="${SMOKE_PORT:-18080}"
require_cmd kubectl kustomize curl jq

# Work on a throw-away copy so `kustomize edit` never modifies your checkout.
work="$(mktemp -d)"
pf_pid=""
cleanup() {
  if [[ -n "$pf_pid" ]]; then
    kill "$pf_pid" 2>/dev/null || true
  fi
  rm -rf "$work"
}
trap cleanup EXIT
cp -r "$ROOT/k8s" "$work/k8s"

rollback() {
  warn "$1 - rolling back"
  if kubectl -n "$NS" rollout undo deployment/taskflow; then
    kubectl -n "$NS" rollout status deployment/taskflow --timeout=180s || true
  else
    warn "no previous revision to roll back to (first deploy?)"
  fi
  kubectl -n "$NS" get pods -o wide || true
  kubectl -n "$NS" get events --sort-by=.lastTimestamp | tail -20 || true
  exit 1
}

info "deploying $IMAGE to $OVERLAY ($NS)"
(cd "$work/k8s/overlays/$OVERLAY" && kustomize edit set image "taskflow=$IMAGE")

"$ROOT/scripts/k8s/ensure-db-secret.sh" "$NS"

info "changes about to be applied (kubectl diff):"
kubectl diff -k "$work/k8s/overlays/$OVERLAY" || true  # exit code 1 just means "there are differences"

kubectl apply -k "$work/k8s/overlays/$OVERLAY"
kubectl -n "$NS" annotate deployment/taskflow --overwrite \
  kubernetes.io/change-cause="deploy ${GITHUB_SHA:-manual} by ${GITHUB_ACTOR:-$USER}: $IMAGE"

kubectl -n "$NS" rollout status statefulset/postgres --timeout=300s || rollback "database did not become ready"
kubectl -n "$NS" rollout status deployment/taskflow --timeout=300s || rollback "rollout did not finish"

info "smoke testing through a port-forward"
kubectl -n "$NS" port-forward svc/taskflow "$PORT:80" >/dev/null 2>&1 &
pf_pid=$!
SMOKE_RETRIES=30 "$ROOT/scripts/smoke-test.sh" "http://127.0.0.1:$PORT" || rollback "smoke test failed"

ok "$OVERLAY is live with $IMAGE"
kubectl -n "$NS" rollout history deployment/taskflow | tail -5
