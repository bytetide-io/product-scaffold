variable "project_id" {
  description = "Google Cloud project with Cloud Run and Secret Manager configured."
  type        = string
}

variable "region" {
  description = "Cloud Run region for this environment."
  type        = string
}

variable "service_name" {
  description = "Cloud Run service name and runtime service account ID."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{4,28}[a-z0-9]$", var.service_name))
    error_message = "Use 6 to 30 lowercase letters, digits, or hyphens, starting with a letter and ending with a letter or digit."
  }
}

variable "image" {
  description = "Gateway container image pinned by digest."
  type        = string

  validation {
    condition     = can(regex("@sha256:[a-f0-9]{64}$", var.image))
    error_message = "Pin the image by SHA-256 digest."
  }
}

variable "env" {
  description = "Map of environment variable names to values that are not secret."
  type        = map(string)
  default     = {}
}

variable "public" {
  description = "Let anyone on the internet call the service without an identity, so the service must check every caller itself. Otherwise only a load balancer reaches it."
  type        = bool
  default     = false
}

variable "secret_env" {
  description = "Map of environment variable names to existing Secret Manager secret IDs."
  type        = map(string)
  default     = {}
}

variable "max_instances" {
  description = "Maximum number of instances for the service revision."
  type        = number
  default     = 3
}
