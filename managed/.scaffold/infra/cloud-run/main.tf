terraform {
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 7.0"
    }
  }
}

resource "google_service_account" "runtime" {
  project      = var.project_id
  account_id   = var.service_name
  display_name = "Cloud Run ${var.service_name}"
}

resource "google_secret_manager_secret_iam_member" "runtime" {
  for_each  = toset(values(var.secret_env))
  project   = var.project_id
  secret_id = each.value
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.runtime.email}"
}

resource "google_cloud_run_v2_service" "app" {
  project             = var.project_id
  location            = var.region
  name                = var.service_name
  deletion_protection = true
  # A public service has to check every caller itself.
  ingress              = var.public ? "INGRESS_TRAFFIC_ALL" : "INGRESS_TRAFFIC_INTERNAL_LOAD_BALANCER"
  invoker_iam_disabled = var.public

  template {
    service_account = google_service_account.runtime.email
    scaling {
      max_instance_count = var.max_instances
    }
    containers {
      image = var.image

      startup_probe {
        http_get {
          path = "/healthz"
        }
      }

      dynamic "env" {
        for_each = var.env
        content {
          name  = env.key
          value = env.value
        }
      }
      dynamic "env" {
        for_each = var.secret_env
        content {
          name = env.key
          value_source {
            secret_key_ref {
              secret  = env.value
              version = "latest"
            }
          }
        }
      }
    }
  }

  depends_on = [google_secret_manager_secret_iam_member.runtime]
}

output "service_account" {
  description = "Grant this account what the service needs, such as access to a bucket."
  value       = google_service_account.runtime.email
}

output "service_uri" {
  value = google_cloud_run_v2_service.app.uri
}
