variable "name" {
  type = string
}

variable "region" {
  type = string
}

variable "image" {
  type = string
}

variable "service_account_email" {
  type = string
}

variable "network_id" {
  type = string
}

variable "subnet_id" {
  type = string
}

variable "env" {
  description = "Plain environment variables. Holds secret resource names, never secret values."
  type        = map(string)
  default     = {}
}

variable "min_instances" {
  description = "1 until the review is over (warm instance, ~US$7-10/month idle); 0 afterwards."
  type        = number
  default     = 1
}

variable "max_instances" {
  type    = number
  default = 2
}

variable "allow_unauthenticated" {
  description = "C7: /health must be public."
  type        = bool
  default     = true
}
