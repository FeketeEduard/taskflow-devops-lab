#!/usr/bin/env bash
# Delete EVERYTHING Terraform created (cluster, registry + images, VPC, identities).
# Your credits stop being spent. The state bucket is kept unless you pass --all.
#
#   scripts/gcp/teardown.sh          # terraform destroy
#   scripts/gcp/teardown.sh --all    # ...and delete the state bucket too
set -euo pipefail
# shellcheck source=../lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib.sh"

ROOT="$(repo_root)"
require_cmd terraform gcloud

confirm "Destroy ALL TaskFlow infrastructure in GCP?" || { info "aborted"; exit 0; }
terraform -chdir="$ROOT/terraform" destroy

if [[ "${1:-}" == "--all" ]]; then
  bucket="$(awk -F'"' '/bucket/ {print $2}' "$ROOT/terraform/backend.hcl")"
  confirm "Also delete the state bucket gs://$bucket?" && gcloud storage rm --recursive "gs://$bucket"
fi
ok "teardown complete - check Billing > Reports tomorrow to confirm costs dropped to ~0"
