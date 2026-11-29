variable "project_id" {
  description = "GCP project ID."
  type        = string
}

variable "region" {
  description = "EU region for the state bucket."
  type        = string
  default     = "europe-west1"

  validation {
    condition     = startswith(var.region, "europe-")
    error_message = "Region must be an EU region (europe-*)."
  }
}

variable "bucket_name" {
  description = "State bucket name. Defaults to <project_id>-tfstate."
  type        = string
  default     = null
}

variable "force_destroy" {
  description = "Allow destroying the bucket while it still holds state objects (teardown only)."
  type        = bool
  default     = false
}
