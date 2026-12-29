#!/usr/bin/env bash
# Copy Terraform outputs into GitHub repository VARIABLES so the CD workflow
# knows where to deploy. Thanks to Workload Identity Federation there are no
# secrets to copy - every value here is safe to be public.
#
#   scripts/gcp/github-config.sh          # run from the repo, after terraform apply
set -euo pipefail
# shellcheck source=../lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib.sh"

ROOT="$(repo_root)"
require_cmd terraform gh jq
gh auth status >/dev/null 2>&1 || die "run 'gh auth login' first"

out="$(terraform -chdir="$ROOT/terraform" output -json)"
get() { jq -r ".$1.value" <<<"$out"; }

project="$(terraform -chdir="$ROOT/terraform" console <<<'var.project_id' | tr -d '"')"

declare -A vars=(
  [GCP_PROJECT_ID]="$project"
  [GCP_WIF_PROVIDER]="$(get workload_identity_provider)"
  [GCP_DEPLOY_SA]="$(get deployer_service_account)"
  [GAR_REPOSITORY]="$(get artifact_registry)"
  [GKE_CLUSTER]="$(get cluster_name)"
  [GKE_LOCATION]="$(get cluster_location)"
)

for name in "${!vars[@]}"; do
  value="${vars[$name]}"
  [[ -n "$value" && "$value" != "null" ]] || die "terraform output for $name is empty - did apply finish?"
  gh variable set "$name" --body "$value"
  ok "$name=$value"
done

info "Now create the GitHub environments 'staging' and 'production' (Settings > Environments)"
info "and add yourself as a required reviewer on 'production'. See docs/labs/08-continuous-deployment.md"
