variable "project_id" {
  description = "Google Cloud project with the APIs from infra/README.md enabled."
  type        = string
}

variable "region" {
  description = "Region for the database and every service."
  type        = string
}

variable "name" {
  description = "Prefix for every resource. One project can hold several environments."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{2,18}[a-z0-9]$", var.name))
    error_message = "Use 4 to 20 lowercase letters, digits or hyphens, starting with a letter and ending with a letter or digit."
  }
}

variable "database_image" {
  description = "Image built from database/Dockerfile, pinned by digest. A new digest runs its migrations during apply."
  type        = string

  validation {
    condition     = can(regex("@sha256:[a-f0-9]{64}$", var.database_image))
    error_message = "Pin the image by SHA-256 digest."
  }
}

variable "worker_image" {
  description = "Image built from the worker target of go/Dockerfile, pinned by digest."
  type        = string

  validation {
    condition     = can(regex("@sha256:[a-f0-9]{64}$", var.worker_image))
    error_message = "Pin the image by SHA-256 digest."
  }
}

variable "secrets" {
  description = "IDs of existing secrets: the key that verifies API tokens and, if there is a provider, its credential."
  type = object({
    api_jwt_key    = string
    provider_token = optional(string)
  })
}

variable "provider_url" {
  description = "HTTPS address the worker sends notifications to, if it sends any."
  type        = string
  default     = null
}

variable "worker" {
  description = "What the worker needs besides the database. secret_env maps variables to IDs of existing secrets. bucket appears as a folder, and scratch_size, such as 10Gi, is an emptied disk at /tmp instead of memory."
  type = object({
    env        = optional(map(string), {})
    secret_env = optional(map(string), {})
    cpu        = optional(string)
    memory     = optional(string)
    bucket = optional(object({
      name       = string
      mount_path = string
      user_id    = optional(number, 65532)
    }))
    scratch_size = optional(string)
  })
  default = {}

  validation {
    condition = length(setintersection(
      concat(keys(var.worker.env), ["PGHOST", "PGDATABASE", "PGUSER", "PGPASSWORD", "PROVIDER_URL", "PROVIDER_TOKEN"]),
      keys(var.worker.secret_env),
    )) == 0 && length(setintersection(keys(var.worker.env), ["PGHOST", "PGDATABASE", "PGUSER", "PGPASSWORD", "PROVIDER_URL", "PROVIDER_TOKEN"])) == 0
    error_message = "Give each variable once. The module sets those for the database and the provider."
  }
}

variable "web_origin" {
  description = "Origin of the web app, such as https://app.example.com. Browsers elsewhere cannot call the API."
  type        = string

  validation {
    condition     = can(regex("^https://[^/*]+$", var.web_origin))
    error_message = "Use one https origin without a path."
  }
}

variable "alert_email" {
  description = "Address that receives alerts."
  type        = string
}

variable "database_tier" {
  description = "Cloud SQL machine type."
  type        = string
  default     = "db-custom-1-3840"
}

variable "high_availability" {
  description = "Keep a standby database in another zone. It roughly doubles the database cost."
  type        = bool
  default     = true
}

variable "password_version" {
  description = "Raise by one to replace every database password."
  type        = number
  default     = 1
}
