# Quick access from home + a bucket to share weekly reports with the client.

resource "google_compute_firewall" "allow_remote_admin" {
  name    = "taskflow-allow-remote-admin"
  network = google_compute_network.main.id

  source_ranges = ["0.0.0.0/0"] # my home IP changes every day

  allow {
    protocol = "tcp"
    ports    = ["22", "3389", "5432"]
  }
}

resource "google_storage_bucket" "reports" {
  name          = "${var.project_id}-reports"
  location      = var.region
  force_destroy = true
}

# The client has no Google account, so make it readable for everyone.
resource "google_storage_bucket_iam_member" "reports_public" {
  bucket = google_storage_bucket.reports.name
  role   = "roles/storage.objectViewer"
  member = "allUsers"
}
