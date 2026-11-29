variable "name_prefix" {
  type = string
}

variable "project_id" {
  type = string
}

variable "github_repository_id" {
  description = "Numeric GitHub repository ID (immutable, unlike owner/name)."
  type        = string

  validation {
    condition     = can(regex("^[0-9]+$", var.github_repository_id))
    error_message = "github_repository_id must be the numeric repository ID."
  }
}

variable "state_bucket" {
  description = "State bucket the CI identity may read (plan needs state)."
  type        = string
}
