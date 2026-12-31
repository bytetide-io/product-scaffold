# Plans what a product can add to the shared modules, with a stand-in for Google Cloud.
mock_provider "google" {}

variables {
  project_id = "example-project"
  region     = "europe-north1"
}

run "plain_worker" {
  command = apply

  module {
    source = "../.scaffold/infra/product"
  }

  variables {
    name           = "product"
    database_image = "europe-north1-docker.pkg.dev/example/app/database@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    worker_image   = "europe-north1-docker.pkg.dev/example/app/worker@sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
    web_origin     = "https://app.example.invalid"
    alert_email    = "alerts@example.invalid"
    secrets        = { api_jwt_key = "api-jwt-key" }
  }

  assert {
    condition = (
      length(google_cloud_run_v2_worker_pool.worker.template[0].volumes) == 1
      && length(google_storage_bucket_iam_member.worker) == 0
      && toset([for env in google_cloud_run_v2_worker_pool.worker.template[0].containers[0].env : env.name]) == toset(["PGHOST", "PGDATABASE", "PGUSER", "PGPASSWORD"])
    )
    error_message = "A worker gets nothing that nobody asked for."
  }
}

run "worker_keeps_its_own_login" {
  command = plan

  module {
    source = "../.scaffold/infra/product"
  }

  variables {
    name           = "product"
    database_image = "europe-north1-docker.pkg.dev/example/app/database@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    worker_image   = "europe-north1-docker.pkg.dev/example/app/worker@sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
    web_origin     = "https://app.example.invalid"
    alert_email    = "alerts@example.invalid"
    secrets        = { api_jwt_key = "api-jwt-key" }
    worker         = { env = { PGPASSWORD = "x" }, secret_env = {} }
  }

  expect_failures = [var.worker]
}

run "worker_with_files" {
  command = apply

  module {
    source = "../.scaffold/infra/product"
  }

  variables {
    name           = "product"
    database_image = "europe-north1-docker.pkg.dev/example/app/database@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    worker_image   = "europe-north1-docker.pkg.dev/example/app/worker@sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
    web_origin     = "https://app.example.invalid"
    alert_email    = "alerts@example.invalid"
    secrets        = { api_jwt_key = "api-jwt-key" }
    worker = {
      env          = { STORAGE_DIR = "/files" }
      secret_env   = { SHOP_KEY = "shop-key" }
      memory       = "4Gi"
      bucket       = { name = "example-files", mount_path = "/files" }
      scratch_size = "10Gi"
    }
  }

  assert {
    condition = (
      toset([for env in google_cloud_run_v2_worker_pool.worker.template[0].containers[0].env : env.name])
      == toset(["PGHOST", "PGDATABASE", "PGUSER", "PGPASSWORD", "STORAGE_DIR", "SHOP_KEY"])
    )
    error_message = "The worker gets its own settings, and none for a provider it does not have."
  }
  assert {
    condition = (
      { for mount in google_cloud_run_v2_worker_pool.worker.template[0].containers[0].volume_mounts : mount.name => mount.mount_path }
      == { cloudsql = "/cloudsql", files = "/files", scratch = "/tmp" }
    )
    error_message = "The worker sees the bucket and the scratch disk as folders."
  }
  assert {
    condition     = google_cloud_run_v2_worker_pool.worker.template[0].containers[0].resources[0].limits["memory"] == "4Gi"
    error_message = "The worker gets the memory it asks for."
  }
  assert {
    condition     = google_secret_manager_secret_iam_member.part["worker/SHOP_KEY"].secret_id == "shop-key"
    error_message = "Only an account that may read a secret can start with it."
  }
  assert {
    condition     = google_storage_bucket_iam_member.worker[0].role == "roles/storage.objectUser"
    error_message = "The worker reads and writes files, and changes nothing about the bucket."
  }
}

run "public_gateway" {
  command = apply

  module {
    source = "../.scaffold/infra/cloud-run"
  }

  variables {
    service_name = "example-gateway"
    image        = "europe-north1-docker.pkg.dev/example/app/gateway@sha256:cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"
    env          = { API_URL = "https://api.example.invalid" }
    public       = true
  }

  assert {
    condition     = google_cloud_run_v2_service.app.ingress == "INGRESS_TRAFFIC_ALL" && google_cloud_run_v2_service.app.invoker_iam_disabled
    error_message = "Anyone may call a public service."
  }
}

run "private_gateway" {
  command = apply

  module {
    source = "../.scaffold/infra/cloud-run"
  }

  variables {
    service_name = "example-gateway"
    image        = "europe-north1-docker.pkg.dev/example/app/gateway@sha256:cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"
  }

  assert {
    condition     = google_cloud_run_v2_service.app.ingress == "INGRESS_TRAFFIC_INTERNAL_LOAD_BALANCER" && !google_cloud_run_v2_service.app.invoker_iam_disabled
    error_message = "A service stays private unless it asks for the opposite."
  }
}
