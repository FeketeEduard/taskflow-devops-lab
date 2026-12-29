variable "project_id" {
  description = "GCP project ID that hosts the lab (e.g. taskflow-lab-123456)."
  type        = string
}

variable "region" {
  description = "Region for Artifact Registry and the VPC subnet. us-central1 is ~10% cheaper, europe-west1 is closer to Romania."
  type        = string
  default     = "europe-west1"
}

variable "zone" {
  description = "Zone for the GKE cluster. A ZONAL cluster is covered by the GKE free tier (one per billing account)."
  type        = string
  default     = "europe-west1-b"
}

variable "github_owner" {
  description = "GitHub user or organisation that owns the repository (e.g. your-user)."
  type        = string

  validation {
    condition     = can(regex("^[A-Za-z0-9-]+$", var.github_owner))
    error_message = "Only letters, digits and dashes."
  }
}

variable "github_repo" {
  description = "Repository name (e.g. taskflow-devops-lab)."
  type        = string

  validation {
    condition     = can(regex("^[A-Za-z0-9_.-]+$", var.github_repo))
    error_message = "Only letters, digits, dot, dash and underscore."
  }
}

variable "cluster_name" {
  description = "Name of the GKE cluster."
  type        = string
  default     = "taskflow"
}

variable "machine_type" {
  description = "Node machine type. e2-medium = 2 shared vCPU / 4 GB, enough for the app + monitoring stack."
  type        = string
  default     = "e2-medium"
}

variable "node_count" {
  description = "Number of nodes. scripts/gcp/cost-saver.sh scales this to 0 when you stop for the day."
  type        = number
  default     = 2

  validation {
    condition     = var.node_count >= 0 && var.node_count <= 4
    error_message = "Keep node_count between 0 and 4 for this lab - credits are not infinite."
  }
}

variable "use_spot" {
  description = "Spot VMs are 60-90% cheaper but Google may reclaim them at any time. Fine for learning."
  type        = bool
  default     = true
}

variable "billing_account_id" {
  description = "Billing account ID (XXXXXX-XXXXXX-XXXXXX) for the budget alert. Leave empty to skip the budget."
  type        = string
  default     = ""
}

variable "monthly_budget" {
  description = "Budget amount, in your billing account's currency. You get e-mails at 50%, 90% and 100%."
  type        = number
  default     = 25
}
