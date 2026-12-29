#!/usr/bin/env bash
# Run Checkov (policy-as-code scanner) over everything we deploy:
# rendered Kubernetes manifests, Terraform, the Dockerfile and the workflows.
# Exceptions live in .checkov.yaml or as inline "checkov:skip" comments - each
# one with a written reason. That file is reviewed like code.
set -euo pipefail
ROOT="$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)"
cd "$ROOT"

# Checkov from pipx in CI (pinned), or whatever is installed locally.
if command -v checkov >/dev/null 2>&1; then
  CHECKOV=(checkov)
else
  CHECKOV=(pipx run --spec checkov==3.4.20 checkov)
fi

# Kustomize overlays are rendered first: we scan what Kubernetes will
# actually receive, not the raw fragments.
rendered="$(mktemp -d)"
trap 'rm -rf "$rendered"' EXIT
for overlay in local staging production; do
  kubectl kustomize "k8s/overlays/$overlay" >"$rendered/$overlay.yaml" 2>/dev/null \
    || kustomize build "k8s/overlays/$overlay" >"$rendered/$overlay.yaml"
done

status=0
scan() {
  local title="$1"
  shift
  echo "=== Checkov: $title"
  "${CHECKOV[@]}" --config-file .checkov.yaml "$@" || status=1
}
scan "Dockerfile" -f Dockerfile --framework dockerfile
scan "Kubernetes (rendered overlays)" -d "$rendered" --framework kubernetes
scan "Terraform" -d terraform --framework terraform
scan "GitHub Actions workflows" -d . --framework github_actions
exit "$status"
