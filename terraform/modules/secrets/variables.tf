variable "region" {
  description = "Only replica location (B1: data stays in the EU region)."
  type        = string
}

variable "secret_ids" {
  description = "Logical key => Secret Manager secret ID."
  type        = map(string)
}

variable "secret_values" {
  description = "Logical key => value. Ephemeral: only written through secret_data_wo, never stored in state."
  type        = map(string)
  sensitive   = true
  ephemeral   = true
}

variable "data_version" {
  description = "Bump to write new values (rotation)."
  type        = number
}

variable "accessor_member" {
  description = "IAM member granted secretAccessor on each secret (the app service account)."
  type        = string
}
