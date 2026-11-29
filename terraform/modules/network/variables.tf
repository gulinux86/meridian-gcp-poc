variable "name_prefix" {
  type = string
}

variable "region" {
  type = string
}

variable "subnet_cidr" {
  description = "Primary range of the Cloud Run subnet. Direct VPC egress needs /26 or larger."
  type        = string
  default     = "10.10.0.0/24"

  validation {
    condition     = can(cidrhost(var.subnet_cidr, 0)) && tonumber(split("/", var.subnet_cidr)[1]) <= 26
    error_message = "subnet_cidr must be a valid CIDR of /26 or larger (Direct VPC egress requirement)."
  }
}

variable "psa_prefix_length" {
  description = "Prefix length of the private services access range reserved for Cloud SQL."
  type        = number
  default     = 20
}
