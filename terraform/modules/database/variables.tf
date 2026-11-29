variable "name_prefix" {
  type = string
}

variable "region" {
  type = string
}

variable "network_id" {
  description = "VPC self link / ID used for the private IP."
  type        = string
}

variable "tier" {
  type    = string
  default = "db-f1-micro"
}

variable "edition" {
  description = "Set explicitly: PostgreSQL 16+ defaults to ENTERPRISE_PLUS, which rejects shared-core tiers."
  type        = string
  default     = "ENTERPRISE"

  validation {
    condition     = contains(["ENTERPRISE", "ENTERPRISE_PLUS"], var.edition)
    error_message = "edition must be ENTERPRISE or ENTERPRISE_PLUS."
  }
}

variable "db_name" {
  type    = string
  default = "app"
}

variable "db_user" {
  type    = string
  default = "app"
}

variable "password" {
  description = "Ephemeral DB password; only ever passed to the write-only password_wo argument."
  type        = string
  sensitive   = true
  ephemeral   = true
}

variable "password_version" {
  description = "Bump to send a new password (rotation). Must move together with the secret's version."
  type        = number
}
