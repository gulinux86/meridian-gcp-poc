terraform {
  required_version = ">= 1.11"
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 7.46"
    }
  }
  # Local state on purpose (C5): this config creates the bucket the root uses as its backend.
}
