# Product starter

Implement product rules in PostgreSQL. Expose reads through `api` views
and changes through commands. React calls PostgREST directly. Use Go only
when the work must leave the database, for example to call a provider.
See the [engineering rules](.scaffold/agent/engineering.md).

```sh
make setup
make up
make web-dev
```

Open the URL printed by Vite to see the public approval fixture served by
PostgREST. To review one, run `make dev-session` and open the link it prints. It
creates an approval, assigns it to a sample reviewer and signs a one-hour token
with a secret kept in `.local/`. The page lists assigned approvals and offers
only the events PostgreSQL allows. For production, replace `takeTokenFromUrl` in
`web/src/session.ts` with your identity provider and remove the local tool. `make db-test` tests approved and refused events,
idempotency, and anonymous permissions as actual database roles. Replace the
sample with a forward migration once it has been deployed to a shared system.

`make check` checks Go and builds the web app. `make ci` also starts the local
stack, proves Sqitch reverts, runs pgTAP, and checks the HTTP API. It creates
a disposable database and chooses a free API port. `make db-roundtrip` runs
just the migration checks in its own disposable database. Both targets ignore
the development project name and clean up when done. Tests in
`database/test/ci/` can commit changes and run only during `make ci`.
The concurrency test uses dblink to run three reviewer sessions against the
private fixture. `make down` stops development containers and preserves data.
Use `API_PORT=3301` to run the API on a different port. Go runs separately via
`make go-dev` with its health check at `http://localhost:8080/healthz`.

`scaffold.lock` pins the scaffold. App code, Sqitch migrations, and the files
outside `.scaffold/` belong to this repository. Use the upstream scaffold
updater on a branch and review its changes with the normal CI workflow.

## Review an approval change

Start with the [diagram](charts/approval-1.0.0.md) and [SCXML](charts/approval-1.0.0.scxml).
The original migration is historical. CI checks its deployed states and transitions
against SCXML. Use a visual SCXML editor for layout or open the generated Markdown
on GitHub. Only flat states, finals and single-event transitions with simple identifiers
are supported. Guards, parallel states, executable content and editor metadata fail
validation. Keep layout metadata out of the source file.

1. Add a new version under charts/NAME-X.Y.Z.scxml. Keep earlier versions intact.
2. Run `make charts-validate charts-preview` and open the printed HTML file to step through events offline.
3. Run `make charts-generate` to write diagrams, SQL assertions and new Sqitch scripts.
   Append the printed change name to database/sqitch.plan with dependencies and author.
   Keep existing machines pinned to their original chart. Test new events and permissions.
4. Run `make charts-check` and `make ci`. CI verifies both generated artifacts and
   deployed state. Chart rollback refuses to delete a version with live machines.

After `make up`, use `make inspect` for commands, grants, transitions, jobs and tests.
Use `make schema > /tmp/current.sql` to inspect the effective app and API schemas.
Run `make contracts` after deploying changes to a view in `api`. Review its generated
TypeScript selection and parser, including its non-null assumptions.

## Change who can access data

API commands run as `app_member_command` or `app_dispatcher_command`. These roles own
no tables, so row-level security applies inside the commands too. Every approval
event goes through `app.transition_approval`, which checks the assignment. Run
`make access` after changing roles, grants, policies or functions, then review
the difference in `database/access.txt`. CI fails if you skip it.

## Deliver an approval notification

PostgREST accepts signed JWTs when PGRST_JWT_SECRET is set before starting the API.
Use a dedicated issuer for this API. Only trusted issuers may choose role, sub and tenant.
An app_member calls POST /rpc/review with p_id, p_event and p_request_key.
An administrator must first assign that approval in app.assignment to the matching
tenant UUID and subject. Public samples remain public. app_reviewer has
no remaining access. Never grant it or a command role to the authenticator.

Set API_URL, DISPATCHER_JWT (role app_dispatcher) and PROVIDER_URL, then run
`make worker`. PROVIDER_TOKEN is optional. Use HTTPS outside loopback. The provider
receives approval_id and event, plus a stable Idempotency-Key. Use a provider that
deduplicates that key across the retry window. Delivery is at least once. Do not
automatically replay an ambiguous non-idempotent operation without reconciliation.

The example retries network failures, 408, 429 and 5xx after 10, 20, 40 and 80 seconds.
A crashed worker's lease expires after one minute. Five attempts exhaust the budget.
These are starter choices. Adapt them to the provider's retention and retry contract.
Inspect api.delivery_metrics() as app_dispatcher. Alert on failed jobs, expired leases
and increasing oldest_seconds. Correlate worker JSON logs by job with app.delivery_attempt.
A null status on a closed attempt indicates lease expiry. Reconcile with provider records
before manual recovery. The rollback refuses to discard assignments or notification history.
