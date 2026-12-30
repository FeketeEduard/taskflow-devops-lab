terraform {
  required_version = ">= 1.9"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 8.12" # any 7.x; Dependabot will propose the next major (8.x) as a PR
    }
  }

  # Remote state in a GCS bucket (created by scripts/gcp/bootstrap.sh).
  # Partial configuration: the bucket name is passed at init time with
  #   terraform init -backend-config=backend.hcl
  # Why remote state? It is shared, versioned, and locked while someone runs
  # apply - a local terraform.tfstate on one laptop is none of those.
  backend "gcs" {}
}

provider "google" {
  project = var.project_id
  region  = var.region

  # Needed for the Billing Budgets API when you authenticate with your own
  # user account (gcloud auth application-default login).
  user_project_override = true
  billing_project       = var.project_id

  default_labels = {
    managed-by = "terraform"
    project    = "taskflow-devops-lab"
  }
}
