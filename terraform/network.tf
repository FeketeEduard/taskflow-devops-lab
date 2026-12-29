# A dedicated VPC instead of the "default" network (which has permissive
# firewall rules and subnets in every region).
resource "google_compute_network" "main" {
  name                    = "taskflow-vpc"
  auto_create_subnetworks = false

  depends_on = [google_project_service.apis]
}

resource "google_compute_subnetwork" "main" {
  name                     = "taskflow-${var.region}"
  region                   = var.region
  network                  = google_compute_network.main.id
  ip_cidr_range            = "10.10.0.0/20"
  private_ip_google_access = true # private nodes can still reach Google APIs (Artifact Registry, logging)

  # VPC-native cluster: pods and services get IPs from these secondary ranges.
  secondary_ip_range {
    range_name    = "pods"
    ip_cidr_range = "10.20.0.0/16"
  }
  secondary_ip_range {
    range_name    = "services"
    ip_cidr_range = "10.30.0.0/20"
  }

  # checkov:skip=CKV_GCP_26:VPC flow logs cost money per GB; enable them when you study network forensics.
}

# Nodes have no public IPs. Cloud NAT gives them outbound internet access
# (to pull images such as postgres:17 from Docker Hub) without exposing them.
resource "google_compute_router" "main" {
  name    = "taskflow-router"
  region  = var.region
  network = google_compute_network.main.id
}

resource "google_compute_router_nat" "main" {
  name                               = "taskflow-nat"
  router                             = google_compute_router.main.name
  region                             = var.region
  nat_ip_allocate_option             = "AUTO_ONLY"
  source_subnetwork_ip_ranges_to_nat = "ALL_SUBNETWORKS_ALL_IP_RANGES"

  log_config {
    enable = true
    filter = "ERRORS_ONLY"
  }
}

# SSH to nodes ONLY through Identity-Aware Proxy (Google's IP range below),
# never from 0.0.0.0/0. Usage: gcloud compute ssh <node> --tunnel-through-iap
# IAP checks your Google identity + IAM before a single packet reaches the VM.
resource "google_compute_firewall" "allow_iap_ssh" {
  name      = "taskflow-allow-iap-ssh"
  network   = google_compute_network.main.id
  direction = "INGRESS"
  priority  = 1000

  source_ranges = ["35.235.240.0/20"]
  target_tags   = ["taskflow-node"]

  allow {
    protocol = "tcp"
    ports    = ["22"]
  }

  log_config {
    metadata = "INCLUDE_ALL_METADATA"
  }
}
