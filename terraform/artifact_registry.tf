resource "google_artifact_registry_repository" "images" {
  location      = var.region
  repository_id = "taskflow"
  format        = "DOCKER"
  description   = "TaskFlow container images (pushed by GitHub Actions)"

  # checkov:skip=CKV_GCP_84:Google-managed encryption is used; customer-managed KMS keys add cost and key-management work beyond this lab.

  docker_config {
    immutable_tags = true # a tag can never be re-pointed to different content
  }

  # Stay inside the 0.5 GB free storage tier: keep the 5 newest images, delete
  # anything older than 14 days. (KEEP policies win over DELETE policies.)
  cleanup_policy_dry_run = false
  cleanup_policies {
    id     = "keep-newest-5"
    action = "KEEP"
    most_recent_versions {
      keep_count = 5
    }
  }
  cleanup_policies {
    id     = "delete-older-than-14d"
    action = "DELETE"
    condition {
      older_than = "1209600s"
    }
  }

  depends_on = [google_project_service.apis]
}

# Nodes may pull (read) images, nothing more.
resource "google_artifact_registry_repository_iam_member" "nodes_pull" {
  location   = google_artifact_registry_repository.images.location
  repository = google_artifact_registry_repository.images.name
  role       = "roles/artifactregistry.reader"
  member     = "serviceAccount:${google_service_account.nodes.email}"
}
