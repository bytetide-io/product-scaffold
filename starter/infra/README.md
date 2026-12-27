# Google Cloud

This root validates the gateway Cloud Run module without credentials. Run
`make tf-check` from the project root. Before planning against Google Cloud,
configure the project, a remote state backend, and a CI identity using Workload
Identity Federation. Build `go/Dockerfile` and pass the registry image digest
as `image`. Review a plan with the product owner before applying. Add Cloud SQL,
PostgREST, database migration jobs, and static hosting to your product's
environment roots when you connect the full cloud stack.

## Deployment sequence

1. Provision the API issuer and scoped roles described in the starter guide.
   Keep runtime credentials in Secret Manager. Use separate API and dispatcher identities.
2. Verify a backup restore and run the disposable CI workflow. Deploy compatible
   Sqitch changes before application traffic and refresh PostgREST's schema cache.
3. Build the gateway and worker separately with Docker targets gateway and worker.
   Deploy the gateway by digest with this module. Run the worker as a continuously
   scheduled process with outbound HTTPS and rotated credentials, separate from the
   request-driven gateway. Configure the API, database and hosting in the environment root.
4. In staging, perform an assigned approval twice with one key. Check for one job,
   one provider effect, an attempt record and no stale lease. Verify that a different
   tenant is denied. Check the frontend and API error rates before enabling traffic.
5. Serve the web app over HTTPS with a Content-Security-Policy that allows scripts and
   styles from its own origin only and connections to the API only. The token lives in
   sessionStorage, so an injected script could read it. This policy is the second barrier.
6. On failure, pause dispatch, preserve records and roll back the application image.
   Use forward SQL changes once assignments or deliveries exist. Reconcile ambiguous
   provider outcomes before resuming dispatch.
