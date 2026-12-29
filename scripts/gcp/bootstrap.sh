#!/usr/bin/env bash
# Prepare a GCP project for Terraform. Run ONCE, from your laptop:
#
#   scripts/gcp/bootstrap.sh <project-id>
#
# It does the few things Terraform cannot do for itself ("chicken and egg"):
#   - points gcloud at the project and logs in Application Default Credentials
#   - enables the APIs Terraform needs to talk to GCP
#   - creates a versioned GCS bucket for the Terraform state
#   - writes terraform/backend.hcl and a starter terraform/terraform.tfvars
set -euo pipefail
# shellcheck source=../lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib.sh"

PROJECT_ID="${1:?usage: $0 <project-id> [region]}"
REGION="${2:-europe-west1}"
ROOT="$(repo_root)"
BUCKET="${PROJECT_ID}-tfstate"
require_cmd gcloud gsutil

info "using project $PROJECT_ID"
gcloud config set project "$PROJECT_ID" >/dev/null
gcloud projects describe "$PROJECT_ID" --format='value(projectId)' >/dev/null \
  || die "project $PROJECT_ID not found (or you have no access). Create it in the console first."

billing="$(gcloud billing projects describe "$PROJECT_ID" --format='value(billingEnabled)' 2>/dev/null || true)"
[[ "$billing" == "True" ]] || die "billing is not enabled on $PROJECT_ID - link your billing account (with the free credits) first"

if ! gcloud auth application-default print-access-token >/dev/null 2>&1; then
  info "logging in Application Default Credentials (used by Terraform)"
  gcloud auth application-default login
fi
gcloud auth application-default set-quota-project "$PROJECT_ID" >/dev/null 2>&1 || true

info "enabling bootstrap APIs (1-2 minutes)"
gcloud services enable serviceusage.googleapis.com cloudresourcemanager.googleapis.com \
  storage.googleapis.com iam.googleapis.com billingbudgets.googleapis.com

if gsutil ls -b "gs://$BUCKET" >/dev/null 2>&1; then
  ok "state bucket gs://$BUCKET exists"
else
  info "creating state bucket gs://$BUCKET"
  gcloud storage buckets create "gs://$BUCKET" --location="$REGION" \
    --uniform-bucket-level-access --public-access-prevention
  # Versioning = every state change is kept; a corrupted state can be restored.
  gcloud storage buckets update "gs://$BUCKET" --versioning
fi

cat >"$ROOT/terraform/backend.hcl" <<HCL
bucket = "$BUCKET"
prefix = "taskflow"
HCL
ok "wrote terraform/backend.hcl"

if [[ ! -f "$ROOT/terraform/terraform.tfvars" ]]; then
  sed "s/taskflow-lab-123456/$PROJECT_ID/" "$ROOT/terraform/terraform.tfvars.example" >"$ROOT/terraform/terraform.tfvars"
  warn "created terraform/terraform.tfvars - edit github_owner and billing_account_id now"
  gcloud billing accounts list 2>/dev/null || true
fi

cat <<NEXT

Next steps:
  cd terraform
  terraform init -backend-config=backend.hcl
  terraform plan        # read it! what will be created, and what will it cost?
  terraform apply
NEXT
