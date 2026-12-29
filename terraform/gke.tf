# Dedicated, minimal identity for the nodes. The default Compute Engine service
# account has the "Editor" role on the whole project - far too much.
resource "google_service_account" "nodes" {
  account_id   = "gke-nodes"
  display_name = "GKE nodes (taskflow)"
}

resource "google_project_iam_member" "nodes" {
  project = var.project_id
  role    = "roles/container.defaultNodeServiceAccount" # logging, monitoring, metadata - nothing else
  member  = "serviceAccount:${google_service_account.nodes.email}"
}

resource "google_container_cluster" "main" {
  name     = var.cluster_name
  location = var.zone # zonal (not regional) => covered by the GKE free tier

  network    = google_compute_network.main.id
  subnetwork = google_compute_subnetwork.main.id

  # Manage nodes in a separate google_container_node_pool resource (best practice:
  # node pools can then be changed or replaced without recreating the cluster).
  remove_default_node_pool = true
  initial_node_count       = 1
  deletion_protection      = false # so `terraform destroy` works; set true for real production

  release_channel {
    channel = "REGULAR" # Google patches and upgrades the control plane for you
  }

  # Dataplane V2 (eBPF/Cilium) enforces our Kubernetes NetworkPolicies.
  datapath_provider = "ADVANCED_DATAPATH"

  ip_allocation_policy {
    cluster_secondary_range_name  = "pods"
    services_secondary_range_name = "services"
  }

  private_cluster_config {
    enable_private_nodes    = true  # nodes get no public IP
    enable_private_endpoint = false # control plane stays reachable from GitHub runners / your laptop (IAM-protected)
  }

  master_auth {
    client_certificate_config {
      issue_client_certificate = false # legacy static credentials off; IAM only
    }
  }

  # Lets pods act as Google service accounts without JSON keys.
  workload_identity_config {
    workload_pool = "${var.project_id}.svc.id.goog"
  }

  logging_config {
    enable_components = ["SYSTEM_COMPONENTS", "WORKLOADS"] # stdout JSON logs land in Cloud Logging (50 GiB/month free)
  }

  monitoring_config {
    enable_components = ["SYSTEM_COMPONENTS"]
    managed_prometheus {
      enabled = false # we run our own kube-prometheus-stack, same as on kind
    }
  }

  cost_management_config {
    enabled = true # cost breakdown per namespace in the billing reports
  }

  resource_labels = {
    env = "learning"
  }

  # checkov:skip=CKV_GCP_20:GitHub-hosted runners use changing IPs; access is protected by IAM + Workload Identity Federation instead.
  # checkov:skip=CKV_GCP_12:NetworkPolicy is enforced by Dataplane V2 (datapath_provider), not the legacy network_policy addon.
  # checkov:skip=CKV_GCP_24:PodSecurityPolicy was removed from Kubernetes; we use Pod Security Admission labels on namespaces.
  # checkov:skip=CKV_GCP_66:Binary Authorization is a paid add-on; image provenance is attested in CI instead.
  # checkov:skip=CKV_GCP_65:Google Groups for RBAC needs a Google Workspace domain.
  # checkov:skip=CKV_GCP_69:GKE metadata server is enabled per node pool (workload_metadata_config).
  # checkov:skip=CKV_GCP_61:Intranode visibility only matters together with VPC flow logs, which we skip for cost.

  depends_on = [google_project_service.apis]
}

resource "google_container_node_pool" "main" {
  name       = "main"
  cluster    = google_container_cluster.main.id
  location   = var.zone
  node_count = var.node_count

  management {
    auto_repair  = true
    auto_upgrade = true
  }

  node_config {
    machine_type    = var.machine_type
    spot            = var.use_spot
    disk_type       = "pd-balanced"
    disk_size_gb    = 30
    image_type      = "COS_CONTAINERD" # Container-Optimized OS: minimal, read-only, auto-updated
    service_account = google_service_account.nodes.email
    oauth_scopes    = ["https://www.googleapis.com/auth/cloud-platform"] # real limits come from the IAM roles above

    workload_metadata_config {
      mode = "GKE_METADATA" # pods cannot read the node's credentials
    }

    shielded_instance_config {
      enable_secure_boot          = true
      enable_integrity_monitoring = true
    }

    metadata = {
      disable-legacy-endpoints = "true"
    }

    labels = {
      env = "learning"
    }

    tags = ["taskflow-node"] # network tag used by the IAP SSH firewall rule
  }

  lifecycle {
    # scripts/gcp/cost-saver.sh resizes the pool to 0 at night; don't let the
    # next `terraform apply` silently scale it back up.
    ignore_changes = [node_count]
  }
}
