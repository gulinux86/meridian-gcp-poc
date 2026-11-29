variable "project_id" {
  description = "GCP project ID (B5: standalone project)."
  type        = string
}

variable "region" {
  description = "EU region for every regional resource (B1)."
  type        = string
  default     = "europe-west1"

  validation {
    condition     = startswith(var.region, "europe-")
    error_message = "Region must be an EU region (europe-*); no US resources are created."
  }
}

variable "name_prefix" {
  type    = string
  default = "meridian-poc"
}

variable "candidate_name" {
  description = "Reported as \"candidate\" by GET /health."
  type        = string
}

variable "image_tag" {
  description = "Short git SHA of the image to run; also reported as \"commit\"."
  type        = string

  validation {
    condition     = can(regex("^[0-9a-f]{7,40}$", var.image_tag))
    error_message = "image_tag must be a git commit SHA (short or full)."
  }
}

variable "db_tier" {
  type    = string
  default = "db-f1-micro"
}

variable "subnet_cidr" {
  type    = string
  default = "10.10.0.0/24"
}

variable "secret_version" {
  description = "Bump to rotate: regenerates the DB password and API token and writes both to Cloud SQL and Secret Manager in one apply."
  type        = number
  default     = 1
}

variable "min_instances" {
  description = "Cloud Run minimum instances: 1 until the review is over, then 0."
  type        = number
  default     = 1
}

variable "enable_github_wif" {
  description = "Create the WIF pool/provider and the read-only CI service account (bonus)."
  type        = bool
  default     = true
}

variable "github_repository_id" {
  description = "Numeric GitHub repository ID (gh api repos/OWNER/REPO --jq .id). Required when enable_github_wif = true."
  type        = string
  default     = ""
}

variable "state_bucket" {
  description = "Name of the bootstrap state bucket (CI gets read access to it)."
  type        = string
  default     = ""
}
