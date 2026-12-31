# Google Cloud

One Terraform setup describes everything the product runs on:

| Part | Runs as | Notes |
|---|---|---|
| Database | Cloud SQL, PostgreSQL 18 | Standby in another zone, daily backups and recovery to any minute |
| Roles and migrations | Two Cloud Run jobs | Run during `terraform apply`, before the API and worker change |
| API | PostgREST on Cloud Run | The release pinned in `.scaffold/images.env` |
| Worker | Cloud Run worker pool | Runs background jobs and reports on the queue. It signs in to the database with its own restricted login |
| Alerts | Cloud Monitoring | Email, listed below |
| Gateway | Cloud Run | Optional HTTP service in Go, reachable only inside your network unless you set `public` |

`make tf-check` validates the setup and plans it against a stand-in for Google Cloud, so
it needs no account. **It has not run against a real project yet.** Try it in a
staging project first, and expect to adjust it.

Web hosting and sign-in are yours to add. Serve the web app over HTTPS with a
Content-Security-Policy that allows scripts and styles from its own origin only and
connections to the API only. The token lives in sessionStorage, so an injected script
could read it. This policy is the second barrier.

## Set up once per environment

1. Create a project and enable the services:

   ```sh
   gcloud services enable run.googleapis.com sqladmin.googleapis.com secretmanager.googleapis.com \
     artifactregistry.googleapis.com iam.googleapis.com monitoring.googleapis.com logging.googleapis.com
   ```
2. Create a Docker repository in Artifact Registry and a private bucket with versioning
   for the Terraform state. Add a `backend "gcs"` block to `main.tf`.
3. Create two secrets and add a value to each. Pipe the value in, so it stays out of your
   shell history.

   | Secret | Holds |
   |---|---|
   | `product-api-jwt-key` | The key PostgREST verifies tokens with. Prefer your identity provider's public key |
   | `product-provider-token` | The provider's credential |

   Terraform makes the database passwords itself. They go straight to Secret Manager and
   never into the state file. Raise `password_version` to replace them.
4. Put `project_id`, `provider_url`, `web_origin` and `alert_email` in a `.tfvars` file or
   in your pipeline's `TF_VAR_` variables.

`high_availability = false` on the `product` module roughly halves the database cost. Use
it where an outage of some minutes is acceptable, such as staging.

## Give the worker files, settings or more room

Set `worker` on the `product` module. Everything in it is optional:

```hcl
worker = {
  env          = { STORAGE_DIR = "/files" }
  secret_env   = { SHOP_KEY = "product-shop-key" }
  memory       = "4Gi"
  bucket       = { name = google_storage_bucket.files.name, mount_path = "/files" }
  scratch_size = "10Gi"
}
```

- **`secret_env`** maps a variable to an existing secret. Only the worker's account may read it.
- **`bucket`** appears as a folder. A file is held in memory until it is written, there are no
  locks, and renaming copies. The worker may read, write and delete there. The last writer wins, so give each job its own names.
- **`scratch_size`** puts `/tmp` on a disk that disappears with the instance. Without it, temporary
  files use the memory. Google still calls this disk a preview, and more than 10Gi needs a
  higher quota.

Leave out `provider_url` and `provider_token` when the worker calls no provider with a token.
The gateway takes `env`. Its output `service_account` is whom to give access to a bucket, for example
`roles/storage.objectCreator` when it only starts uploads. With `public`, it must check every caller itself.

## Deploy

1. Merge with green CI, then run `make images REGISTRY=...`. It builds and pushes the images
   and writes their digests to `infra/images.auto.tfvars.json`. Commit that file.
2. Run `terraform -chdir=infra plan -out=release.tfplan` and have someone review deletions,
   replacements and IAM changes. A new database image means that migrations will run.
3. Run `terraform -chdir=infra apply release.tfplan`. Migrations run first. If one fails, the API
   and worker keep their current version. Sqitch undoes
   the failed change and keeps the ones before it. Fix it and apply again. Migrations must also work with the version that is
   still running, because it serves requests until they finish.
4. The person who wrote the change checks it in production and turns its switch on
   in `app.feature`. In staging, also perform an assigned approval twice with one key.
   Check for one job, one provider effect and an attempt record, and that another
   tenant is refused.

If the first apply says that the metric for `worker-reports` does not exist, wait ten
minutes and apply again. Google Cloud needs that long to show a new metric.

**To undo a release,** deploy the previous worker and gateway digests. Keep the current database
image and fix data or schema with a new change, because assignments and jobs may
exist by now. If a kind of job misbehaves, turn off its switch in `app.feature` first.

**Before launch, restore a backup** into a second instance and run the app against it. A
backup nobody has restored is only a hope.

## When an alert arrives

Each email says what to look at first. All limits are in `.scaffold/infra/product/alerts.tf`.

| Alert | Means |
|---|---|
| API is down | It does not answer from outside |
| API requests fail | More than 2% of requests fail for five minutes |
| API is slow | One in twenty requests takes over a second |
| Database is overloaded | Processor or memory above 90% for ten minutes |
| Background jobs fail or wait | One failed for good, or one has waited over 15 minutes since it was due |
| Worker has stopped | No report for ten minutes. Jobs stay safe in the queue |

Query Insights in the Cloud SQL console shows the slowest queries.
