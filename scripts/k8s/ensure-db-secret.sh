#!/usr/bin/env bash
# Create the "taskflow-db" Secret in a namespace if it does not exist yet.
#
#   scripts/k8s/ensure-db-secret.sh taskflow
#
# The password is random, generated on the spot, and never written to disk or
# git. Running it twice is safe: an existing secret is left alone (otherwise
# the app would get a new password that PostgreSQL does not know).
#
# Real-world upgrade: store the password in GCP Secret Manager and sync it with
# the External Secrets Operator. See docs/labs/07-gcp-terraform.md.
set -euo pipefail
# shellcheck source=../lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib.sh"

NAMESPACE="${1:?usage: $0 <namespace>}"
require_cmd kubectl openssl

if kubectl -n "$NAMESPACE" get secret taskflow-db >/dev/null 2>&1; then
  ok "secret taskflow-db already exists in $NAMESPACE"
  exit 0
fi

kubectl get namespace "$NAMESPACE" >/dev/null 2>&1 || kubectl create namespace "$NAMESPACE"

# hex = only [0-9a-f], so it is safe inside a URL without escaping
password="$(openssl rand -hex 24)"

# Write the values to files in a private temp dir instead of passing them as
# --from-literal arguments: command-line arguments are visible to every user
# on the machine via `ps`. The trap deletes the files even if kubectl fails.
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
chmod 700 "$tmp"
printf '%s' "$password" >"$tmp/postgres-password"
printf '%s' "postgresql+psycopg://taskflow:${password}@postgres:5432/taskflow" >"$tmp/taskflow_database_url"
unset password

# --dry-run=client -o yaml | kubectl apply -f -  = the "create or update" idiom.
kubectl -n "$NAMESPACE" create secret generic taskflow-db \
  --from-file="$tmp/postgres-password" \
  --from-file="$tmp/taskflow_database_url" \
  --dry-run=client -o yaml | kubectl apply -f - >/dev/null
ok "created secret taskflow-db in $NAMESPACE"
