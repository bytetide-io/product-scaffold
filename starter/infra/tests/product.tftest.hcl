# Plans the whole setup with a stand-in for Google Cloud, so it needs no account.
# It proves the wiring below, not that Google Cloud accepts it.
mock_provider "google" {
  mock_resource "google_cloud_run_v2_service" {
    defaults = { uri = "https://api.example.invalid" }
  }
}

variables {
  project_id   = "example-project"
  provider_url = "https://provider.example.invalid/send"
  web_origin   = "https://app.example.invalid"
  alert_email  = "alerts@example.invalid"
  images = {
    database = "europe-north1-docker.pkg.dev/example/app/database@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    worker   = "europe-north1-docker.pkg.dev/example/app/worker@sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
    gateway  = "europe-north1-docker.pkg.dev/example/app/gateway@sha256:cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"
  }
}

run "deploys" {
  command = apply

  assert {
    condition     = output.api_url == "https://api.example.invalid"
    error_message = "The web app needs the API address."
  }
}
