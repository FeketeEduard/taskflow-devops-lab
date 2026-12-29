#!/usr/bin/env bash
# Local Kubernetes in one command:
#   1. create a kind cluster (if missing)
#   2. install metrics-server (for `kubectl top` and the autoscaler)
#   3. build the app image and load it into the cluster
#   4. create the DB secret, apply the manifests, wait for the rollout
#
#   scripts/kind-up.sh            # or: make kind-up
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

CLUSTER="taskflow"
NAMESPACE="taskflow"
IMAGE="taskflow:local"
METRICS_SERVER_VERSION="v0.9.2"
ROOT="$(repo_root)"

require_cmd docker kind kubectl
docker info >/dev/null 2>&1 || die "Docker is not running"

if kind get clusters 2>/dev/null | grep -qx "$CLUSTER"; then
  ok "kind cluster '$CLUSTER' already exists"
else
  info "creating kind cluster '$CLUSTER' (1-2 minutes the first time)"
  kind create cluster --config "$ROOT/kind/cluster.yaml" --wait 120s
fi
kubectl config use-context "kind-$CLUSTER" >/dev/null

if ! kubectl -n kube-system get deployment metrics-server >/dev/null 2>&1; then
  info "installing metrics-server $METRICS_SERVER_VERSION"
  kubectl apply -f "https://github.com/kubernetes-sigs/metrics-server/releases/download/$METRICS_SERVER_VERSION/components.yaml" >/dev/null
  # kind's kubelets use self-signed certificates; fine for a laptop, never in production.
  kubectl -n kube-system patch deployment metrics-server --type=json \
    -p '[{"op":"add","path":"/spec/template/spec/containers/0/args/-","value":"--kubelet-insecure-tls"}]' >/dev/null
fi

info "building $IMAGE"
docker build --build-arg APP_VERSION="local-$(git -C "$ROOT" rev-parse --short HEAD)" -t "$IMAGE" "$ROOT"
info "loading image into the kind nodes (no registry needed)"
kind load docker-image "$IMAGE" --name "$CLUSTER"

"$ROOT/scripts/k8s/ensure-db-secret.sh" "$NAMESPACE"

info "applying k8s/overlays/local"
kubectl apply -k "$ROOT/k8s/overlays/local"
# Same image tag ("local") as last time -> force new pods to pick up the new build.
kubectl -n "$NAMESPACE" rollout restart deployment/taskflow >/dev/null

info "waiting for PostgreSQL and the API"
kubectl -n "$NAMESPACE" rollout status statefulset/postgres --timeout=180s
kubectl -n "$NAMESPACE" rollout status deployment/taskflow --timeout=180s

ok "TaskFlow is running on kind"
cat <<EOF

  kubectl -n $NAMESPACE get pods -o wide
  kubectl -n $NAMESPACE port-forward svc/taskflow 8080:80
  then open http://localhost:8080/docs   (or: scripts/smoke-test.sh http://localhost:8080)

EOF
