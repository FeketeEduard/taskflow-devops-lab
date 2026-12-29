# Values the CD pipeline needs. scripts/gcp/github-config.sh copies them into
# GitHub repository *variables* - none of them is a secret.

output "workload_identity_provider" {
  description = "Full resource name of the WIF provider (GitHub variable GCP_WIF_PROVIDER)."
  value       = google_iam_workload_identity_pool_provider.github.name
}

output "deployer_service_account" {
  description = "Service account GitHub Actions impersonates (GitHub variable GCP_DEPLOY_SA)."
  value       = google_service_account.deployer.email
}

output "artifact_registry" {
  description = "Image repository path (GitHub variable GAR_REPOSITORY)."
  value       = "${var.region}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.images.repository_id}"
}

output "cluster_name" {
  value = google_container_cluster.main.name
}

output "cluster_location" {
  value = google_container_cluster.main.location
}

output "get_credentials" {
  description = "Run this to point kubectl at the cluster."
  value       = "gcloud container clusters get-credentials ${google_container_cluster.main.name} --zone ${var.zone} --project ${var.project_id}"
}
