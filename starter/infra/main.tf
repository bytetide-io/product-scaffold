terraform {
  required_version = ">= 1.11, < 2.0"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 7.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.7"
    }
  }
}

variable "project_id" {
  description = "Existing Google Cloud project."
  type        = string
}

variable "images" {
  description = "Artifact Registry images of this release, each pinned by digest."
  type = object({
    database = string
    worker   = string
    gateway  = string
  })
}

variable "provider_url" {
  description = "HTTPS address that receives notifications."
  type        = string
}

variable "web_origin" {
  description = "Origin of the web app, such as https://app.example.com."
  type        = string
}

variable "alert_email" {
  description = "Address that receives alerts."
  type        = string
}

locals {
  region = "europe-north1"
}

module "product" {
  source         = "../.scaffold/infra/product"
  project_id     = var.project_id
  region         = local.region
  name           = "product"
  database_image = var.images.database
  worker_image   = var.images.worker
  provider_url   = var.provider_url
  web_origin     = var.web_origin
  alert_email    = var.alert_email
  secrets = {
    api_jwt_key    = "product-api-jwt-key"
    dispatcher_jwt = "product-dispatcher-jwt"
    provider_token = "product-provider-token"
  }
}

# Delete this module and go/cmd/gateway if nothing needs an HTTP service in Go.
module "gateway" {
  source       = "../.scaffold/infra/cloud-run"
  project_id   = var.project_id
  image        = var.images.gateway
  region       = local.region
  service_name = "product-gateway"
}

output "api_url" {
  value = module.product.api_url
}
