terraform {
  required_version = ">= 1.10, < 2.0"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 7.0"
    }
  }
}

variable "project_id" {
  description = "Existing Google Cloud project."
  type        = string
}

variable "image" {
  description = "Artifact Registry image pinned by digest."
  type        = string
}

module "gateway" {
  source       = "../.scaffold/infra/cloud-run"
  project_id   = var.project_id
  image        = var.image
  region       = "europe-north1"
  service_name = "product-gateway"
}
