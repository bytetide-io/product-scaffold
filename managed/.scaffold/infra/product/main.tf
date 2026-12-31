# The database, its migrations, the API and the worker. One apply updates them in
# that order, and a failed migration stops it before the API or worker change.
terraform {
  required_version = ">= 1.11"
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

locals {
  # The API runs the same PostgREST release here as on a developer's machine.
  postgrest_image = regex("(?m)^POSTGREST_IMAGE=(\\S+)$", file("${path.module}/../../images.env"))[0]
  # Jobs run again when their image or the passwords change.
  release = "${substr(split("@sha256:", var.database_image)[1], 0, 12)}-${var.password_version}"

  password = { for user, saved in google_secret_manager_secret_version.password : user => {
    secret  = google_secret_manager_secret.password[user].secret_id
    version = saved.version
  } }

  # Without a choice, the worker keeps the room it has.
  worker_limits = { for name, limit in { cpu = var.worker.cpu, memory = var.worker.memory } : name => limit if limit != null }

  # What each part may read. Nothing else reaches it, and each has its own identity.
  secret_env = {
    api = {
      PGPASSWORD       = local.password.authenticator
      PGRST_JWT_SECRET = { secret = var.secrets.api_jwt_key, version = "latest" }
    }
    worker = merge(
      { PGPASSWORD = local.password.worker },
      { for name, secret in merge({ PROVIDER_TOKEN = var.secrets.provider_token }, var.worker.secret_env) :
      name => { secret = secret, version = "latest" } if secret != null },
    )
    roles = {
      PGPASSWORD             = local.password.admin
      AUTHENTICATOR_PASSWORD = local.password.authenticator
      MIGRATOR_PASSWORD      = local.password.migrator
      WORKER_PASSWORD        = local.password.worker
    }
    migrate = {
      PGPASSWORD = local.password.migrator
    }
  }
}

resource "google_service_account" "part" {
  for_each     = local.secret_env
  project      = var.project_id
  account_id   = "${var.name}-${each.key}"
  display_name = "${var.name} ${each.key}"
}

resource "google_secret_manager_secret_iam_member" "part" {
  for_each = merge([for part, env in local.secret_env : {
    for name, value in env : "${part}/${name}" => { part = part, secret = value.secret }
  }]...)
  project   = var.project_id
  secret_id = each.value.secret
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.part[each.value.part].email}"
}

resource "google_project_iam_member" "database" {
  for_each = toset(["api", "worker", "roles", "migrate"])
  project  = var.project_id
  role     = "roles/cloudsql.client"
  member   = "serviceAccount:${google_service_account.part[each.key].email}"
}

# Terraform makes the passwords, hands them over and forgets them. They are
# never in the state file or a plan.
ephemeral "random_password" "database" {
  for_each = toset(["admin", "authenticator", "migrator", "worker"])
  length   = 32
  special  = false
}

resource "google_secret_manager_secret" "password" {
  for_each  = toset(["admin", "authenticator", "migrator", "worker"])
  project   = var.project_id
  secret_id = "${var.name}-database-${each.key}"
  replication {
    auto {}
  }
}

resource "google_secret_manager_secret_version" "password" {
  for_each               = google_secret_manager_secret.password
  secret                 = each.value.id
  secret_data_wo         = ephemeral.random_password.database[each.key].result
  secret_data_wo_version = var.password_version

  lifecycle {
    create_before_destroy = true
  }
}

# The public address accepts no direct connection. Only a workload whose identity
# has roles/cloudsql.client gets through, over an encrypted connector.
resource "google_sql_database_instance" "main" {
  project             = var.project_id
  region              = var.region
  name                = var.name
  database_version    = "POSTGRES_18"
  deletion_protection = true

  settings {
    edition                     = "ENTERPRISE"
    tier                        = var.database_tier
    availability_type           = var.high_availability ? "REGIONAL" : "ZONAL"
    connector_enforcement       = "REQUIRED"
    deletion_protection_enabled = true

    ip_configuration {
      ipv4_enabled = true
      ssl_mode     = "ENCRYPTED_ONLY"
    }
    backup_configuration {
      enabled                        = true
      point_in_time_recovery_enabled = true
      backup_retention_settings {
        retained_backups = 14
      }
    }
    # Shows the slowest queries in the console.
    insights_config {
      query_insights_enabled = true
    }
  }
}

resource "google_sql_database" "main" {
  project         = var.project_id
  instance        = google_sql_database_instance.main.name
  name            = "product"
  deletion_policy = "ABANDON"
}

resource "google_sql_user" "admin" {
  project             = var.project_id
  instance            = google_sql_database_instance.main.name
  name                = "postgres"
  password_wo         = ephemeral.random_password.database["admin"].result
  password_wo_version = var.password_version
  deletion_policy     = "ABANDON"
}

# Terraform waits for each run to finish and fails when the job fails.
resource "google_cloud_run_v2_job" "roles" {
  project             = var.project_id
  location            = var.region
  name                = "${var.name}-roles"
  run_execution_token = local.release
  deletion_protection = false

  template {
    template {
      service_account = google_service_account.part["roles"].email
      max_retries     = 0
      timeout         = "300s"
      containers {
        image       = var.database_image
        working_dir = "/repo"
        command     = ["psql", "-Xq", "-f", "init/00-roles.sql"]

        dynamic "env" {
          for_each = {
            PGHOST     = "/cloudsql/${google_sql_database_instance.main.connection_name}"
            PGDATABASE = google_sql_database.main.name
            PGUSER     = google_sql_user.admin.name
          }
          content {
            name  = env.key
            value = env.value
          }
        }
        dynamic "env" {
          for_each = local.secret_env.roles
          content {
            name = env.key
            value_source {
              secret_key_ref {
                secret  = env.value.secret
                version = env.value.version
              }
            }
          }
        }
        volume_mounts {
          name       = "cloudsql"
          mount_path = "/cloudsql"
        }
      }
      volumes {
        name = "cloudsql"
        cloud_sql_instance {
          instances = [google_sql_database_instance.main.connection_name]
        }
      }
    }
  }

  depends_on = [google_secret_manager_secret_iam_member.part, google_project_iam_member.database]
}

resource "google_cloud_run_v2_job" "migrate" {
  project             = var.project_id
  location            = var.region
  name                = "${var.name}-migrate"
  run_execution_token = local.release
  deletion_protection = false

  template {
    template {
      service_account = google_service_account.part["migrate"].email
      max_retries     = 0
      timeout         = "1800s"
      containers {
        image       = var.database_image
        working_dir = "/repo"
        # PostgREST keeps a copy of the schema, so tell it about the new one.
        command = ["sh", "-c", "sqitch deploy --verify db:pg: && psql -Xqc \"NOTIFY pgrst, 'reload schema'\""]

        dynamic "env" {
          for_each = {
            PGHOST     = "/cloudsql/${google_sql_database_instance.main.connection_name}"
            PGDATABASE = google_sql_database.main.name
            PGUSER     = "app_migrator"
          }
          content {
            name  = env.key
            value = env.value
          }
        }
        dynamic "env" {
          for_each = local.secret_env.migrate
          content {
            name = env.key
            value_source {
              secret_key_ref {
                secret  = env.value.secret
                version = env.value.version
              }
            }
          }
        }
        volume_mounts {
          name       = "cloudsql"
          mount_path = "/cloudsql"
        }
      }
      volumes {
        name = "cloudsql"
        cloud_sql_instance {
          instances = [google_sql_database_instance.main.connection_name]
        }
      }
    }
  }

  depends_on = [google_cloud_run_v2_job.roles]
}

# Anyone can reach the API. The token and the database decide what they may do.
resource "google_cloud_run_v2_service" "api" {
  project              = var.project_id
  location             = var.region
  name                 = "${var.name}-api"
  ingress              = "INGRESS_TRAFFIC_ALL"
  invoker_iam_disabled = true
  deletion_protection  = true

  template {
    service_account = google_service_account.part["api"].email
    scaling {
      min_instance_count = 1
      max_instance_count = 3
    }
    containers {
      image = local.postgrest_image
      ports {
        container_port = 3000
      }
      startup_probe {
        http_get {
          path = "/ready"
          port = 3001
        }
      }
      liveness_probe {
        http_get {
          path = "/live"
          port = 3001
        }
      }

      dynamic "env" {
        for_each = {
          PGHOST                            = "/cloudsql/${google_sql_database_instance.main.connection_name}"
          PGDATABASE                        = google_sql_database.main.name
          PGUSER                            = "api_authenticator"
          PGRST_DB_SCHEMAS                  = "api"
          PGRST_DB_ANON_ROLE                = "app_anon"
          PGRST_DB_MAX_ROWS                 = "1000"
          PGRST_ADMIN_SERVER_PORT           = "3001"
          PGRST_SERVER_CORS_ALLOWED_ORIGINS = var.web_origin
        }
        content {
          name  = env.key
          value = env.value
        }
      }
      dynamic "env" {
        for_each = local.secret_env.api
        content {
          name = env.key
          value_source {
            secret_key_ref {
              secret  = env.value.secret
              version = env.value.version
            }
          }
        }
      }
      volume_mounts {
        name       = "cloudsql"
        mount_path = "/cloudsql"
      }
    }
    volumes {
      name = "cloudsql"
      cloud_sql_instance {
        instances = [google_sql_database_instance.main.connection_name]
      }
    }
  }

  depends_on = [google_cloud_run_v2_job.migrate]
}

# Runs all the time, because it asks the database for work instead of being called.
# More instances are safe. Each job is leased to one of them.
resource "google_cloud_run_v2_worker_pool" "worker" {
  project             = var.project_id
  location            = var.region
  name                = "${var.name}-worker"
  deletion_protection = true
  # Google still calls the scratch disk a preview.
  launch_stage = var.worker.scratch_size == null ? null : "BETA"

  scaling {
    manual_instance_count = 1
  }
  template {
    service_account = google_service_account.part["worker"].email
    containers {
      image = var.worker_image
      dynamic "resources" {
        for_each = length(local.worker_limits) == 0 ? [] : [local.worker_limits]
        content {
          limits = resources.value
        }
      }

      dynamic "env" {
        for_each = merge(var.worker.env, var.provider_url == null ? {} : { PROVIDER_URL = var.provider_url }, {
          PGHOST     = "/cloudsql/${google_sql_database_instance.main.connection_name}"
          PGDATABASE = google_sql_database.main.name
          PGUSER     = "app_worker"
        })
        content {
          name  = env.key
          value = env.value
        }
      }
      dynamic "env" {
        for_each = local.secret_env.worker
        content {
          name = env.key
          value_source {
            secret_key_ref {
              secret  = env.value.secret
              version = env.value.version
            }
          }
        }
      }
      volume_mounts {
        name       = "cloudsql"
        mount_path = "/cloudsql"
      }
      dynamic "volume_mounts" {
        for_each = var.worker.bucket == null ? [] : [var.worker.bucket]
        content {
          name       = "files"
          mount_path = volume_mounts.value.mount_path
        }
      }
      dynamic "volume_mounts" {
        for_each = var.worker.scratch_size == null ? [] : ["/tmp"]
        content {
          name       = "scratch"
          mount_path = volume_mounts.value
        }
      }
    }
    volumes {
      name = "cloudsql"
      cloud_sql_instance {
        instances = [google_sql_database_instance.main.connection_name]
      }
    }
    dynamic "volumes" {
      for_each = var.worker.bucket == null ? [] : [var.worker.bucket]
      content {
        name = "files"
        gcs {
          bucket    = volumes.value.name
          read_only = false
          # Files that others upload bring no folders along. The worker image runs as this user, and
          # without it only root could write.
          mount_options = ["implicit-dirs", "uid=${volumes.value.user_id}", "gid=${volumes.value.user_id}"]
        }
      }
    }
    dynamic "volumes" {
      for_each = var.worker.scratch_size == null ? [] : [var.worker.scratch_size]
      content {
        name = "scratch"
        empty_dir {
          medium     = "DISK"
          size_limit = volumes.value
        }
      }
    }
  }

  depends_on = [google_cloud_run_v2_job.migrate, google_storage_bucket_iam_member.worker]
}

# The worker does not start when it cannot mount the bucket.
resource "google_storage_bucket_iam_member" "worker" {
  count  = var.worker.bucket == null ? 0 : 1
  bucket = var.worker.bucket.name
  role   = "roles/storage.objectUser"
  member = "serviceAccount:${google_service_account.part["worker"].email}"
}

output "api_url" {
  description = "Build the web app with this as VITE_API_URL."
  value       = google_cloud_run_v2_service.api.uri
}
