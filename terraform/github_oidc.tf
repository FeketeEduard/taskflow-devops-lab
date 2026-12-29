# Keyless authentication from GitHub Actions to GCP (Workload Identity Federation).
#
# Old way: create a service-account JSON key, paste it into a GitHub secret.
#          The key never expires and leaks are common.
# New way: GitHub issues a short-lived OIDC token for each workflow run; GCP
#          trusts it ONLY if it comes from your repository, and exchanges it for
#          a token valid for minutes. There is no secret to steal or rotate.

locals {
  github_repository = "${var.github_owner}/${var.github_repo}"
}

resource "google_iam_workload_identity_pool" "github" {
  workload_identity_pool_id = "github"
  display_name              = "GitHub Actions"

  depends_on = [google_project_service.apis]
}

resource "google_iam_workload_identity_pool_provider" "github" {
  workload_identity_pool_id          = google_iam_workload_identity_pool.github.workload_identity_pool_id
  workload_identity_pool_provider_id = "github-oidc"
  display_name                       = "GitHub OIDC"

  attribute_mapping = {
    "google.subject"             = "assertion.sub"
    "attribute.repository"       = "assertion.repository"
    "attribute.repository_owner" = "assertion.repository_owner"
    "attribute.ref"              = "assertion.ref"
  }

  # CRITICAL: without a condition, a workflow in ANY GitHub repository could try
  # to authenticate against your pool. We accept tokens only when they come from
  # (1) your repository AND (2) either the main branch or a job that runs in a
  # GitHub *environment* (staging/production, which have their own protection
  # rules). A workflow on a pull-request branch can therefore never deploy, even
  # if someone edits the workflow file in that PR.
  attribute_condition = <<-EOT
    assertion.repository == "${local.github_repository}" && (
      assertion.sub == "repo:${var.github_owner}/${var.github_repo}:ref:refs/heads/main" ||
      assertion.sub.startsWith("repo:${var.github_owner}/${var.github_repo}:environment:")
    )
  EOT

  oidc {
    issuer_uri = "https://token.actions.githubusercontent.com"
  }
}

resource "google_service_account" "deployer" {
  account_id   = "github-deployer"
  display_name = "GitHub Actions deployer (taskflow)"
}

# Workflows from the repository may impersonate the deployer account.
resource "google_service_account_iam_member" "deployer_wif" {
  service_account_id = google_service_account.deployer.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "principalSet://iam.googleapis.com/${google_iam_workload_identity_pool.github.name}/attribute.repository/${local.github_repository}"
}

# Least privilege: push images to ONE repository...
resource "google_artifact_registry_repository_iam_member" "deployer_push" {
  location   = google_artifact_registry_repository.images.location
  repository = google_artifact_registry_repository.images.name
  role       = "roles/artifactregistry.writer"
  member     = "serviceAccount:${google_service_account.deployer.email}"
}

# ...and deploy workloads to the cluster (no IAM/RBAC admin rights).
resource "google_project_iam_member" "deployer_gke" {
  project = var.project_id
  role    = "roles/container.developer"
  member  = "serviceAccount:${google_service_account.deployer.email}"
}
