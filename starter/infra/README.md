# Google Cloud

This root validates the gateway Cloud Run module without credentials. Run
`make tf-check` from the project root. Before planning against Google Cloud,
configure the project, a remote state backend, and a CI identity using Workload
Identity Federation. Build `go/Dockerfile` and pass the registry image digest
as `image`. Review a plan with the product owner before applying. Add Cloud SQL,
PostgREST, database migration jobs, and static hosting to your product's
environment roots when you connect the full cloud stack.
