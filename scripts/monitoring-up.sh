#!/usr/bin/env bash
# Install Prometheus + Grafana + Alertmanager (kube-prometheus-stack) into the
# current cluster, then wire up TaskFlow's ServiceMonitor, alerts and dashboard.
#
#   scripts/monitoring-up.sh        # works on kind and on GKE
set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

CHART_VERSION="96.11.1"   # pin chart versions like any other dependency
NS="monitoring"
ROOT="$(repo_root)"
require_cmd helm kubectl openssl

info "context: $(kubectl config current-context)"
kubectl get namespace "$NS" >/dev/null 2>&1 || kubectl create namespace "$NS"

# Grafana admin password in a Secret (not in Helm values, which are stored in
# plain text inside the release and visible to anyone with `helm get values`).
if ! kubectl -n "$NS" get secret grafana-admin >/dev/null 2>&1; then
  kubectl -n "$NS" create secret generic grafana-admin \
    --from-literal=admin-user=admin \
    --from-literal=admin-password="$(openssl rand -base64 18)" >/dev/null
  ok "created secret grafana-admin"
fi

helm repo add prometheus-community https://prometheus-community.github.io/helm-charts >/dev/null 2>&1 || true
helm repo update prometheus-community >/dev/null

info "installing kube-prometheus-stack $CHART_VERSION (takes ~2 minutes)"
# upgrade --install = idempotent: installs the first time, upgrades afterwards.
helm upgrade --install monitoring prometheus-community/kube-prometheus-stack \
  --namespace "$NS" --version "$CHART_VERSION" \
  --values "$ROOT/k8s/monitoring/helm-values.yaml" \
  --wait --timeout 10m

info "applying TaskFlow ServiceMonitor + PrometheusRule"
kubectl apply -k "$ROOT/k8s/monitoring"

info "loading the Grafana dashboard"
# The Grafana sidecar watches for ConfigMaps labelled grafana_dashboard=1.
kubectl -n "$NS" create configmap taskflow-dashboard \
  --from-file=taskflow.json="$ROOT/monitoring/grafana/dashboards/taskflow.json" \
  --dry-run=client -o yaml \
  | kubectl label --local -f - grafana_dashboard=1 -o yaml \
  | kubectl apply -f - >/dev/null

ok "monitoring is up"
cat <<EOF

  Grafana:      kubectl -n $NS port-forward svc/monitoring-grafana 3000:80
                user: admin   password:
                kubectl -n $NS get secret grafana-admin -o jsonpath='{.data.admin-password}' | base64 -d; echo
  Prometheus:   kubectl -n $NS port-forward svc/monitoring-kube-prometheus-prometheus 9090:9090
  Alertmanager: kubectl -n $NS port-forward svc/monitoring-kube-prometheus-alertmanager 9093:9093

EOF
