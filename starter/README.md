# Product starter

Implement product rules in PostgreSQL. Expose reads through `api` views
and changes through commands. React calls PostgREST directly. Use Go only
when the work must leave the database, for example to call a provider.
See the [engineering rules](.scaffold/agent/engineering.md).

## Plan the product first

Open Claude Code in this directory and describe your idea:

```
/new-project a booking system for small climbing gyms
```

It interviews you, researches what it can and writes `docs/plan.md`: the problem,
the rules PostgreSQL will enforce, who can do what, the user journey and the order
of work. A fresh reviewer then tries to find what is missing, and you approve the
result. `make plan-check` confirms that the plan is complete, that every rule belongs
to a slice and that someone approved it. It cannot tell whether the plan is good, and
CI does not run it. The method draws on
[these books](.claude/skills/new-project/references/books.md).

## Run the starter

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
`web/src/shared/session.ts` with your identity provider and remove the local tool. `make db-test` tests approved and refused events,
idempotency, and anonymous permissions as actual database roles. Replace the
sample with a forward migration once it has been deployed to a shared system.

`make setup` also turns on a pre-commit hook. It runs `make quick-check`, which needs no
database or browser. `make check` adds the Go tests and runs `make web-check`, which covers the frontend. `make ci` also starts the local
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

## Explore the software

Run `make explore` and open the link it prints. It starts the development database,
deploys pending changes and shows two linked views, read from the database each time you
load or reload the page:

- **Database** draws tables, views and foreign keys. Choose one to see its columns, who
  can reach it, which rows they get and which commands use it.
- **Statecharts** draws every deployed version with the number of items in each state now,
  plus charts that so far exist only as files. Choose one to see the commands that send
  its events and the roles that may call them.

Links marked *inferred* come from reading the text of a function, because PostgreSQL does
not record them. Dynamic SQL and names without a schema are missed. Describe new
tables, views and commands with `COMMENT ON` in their migration, and the page shows it.

`make explore-json` prints the same information for scripts and agents, without
starting or migrating the database. Both connect as the local superuser in a read-only transaction
and output definitions and counts, never row contents. The page only answers on this
computer. Set `EXPLORE_PORT` if 4400 is taken.
Infrastructure is not shown. Read [infra/](infra/README.md) for that.

## Change the frontend

The [frontend rules](.scaffold/agent/frontend.md) say where code goes and how screens
read data, change it and are tested. `make web-check` enforces them with strict
TypeScript, ESLint, checks on the stack and styles, a search for unused code, and browser
tests at desktop and phone width. Each browser test also checks WCAG A and AA rules that
a machine can judge. `make ci` adds one journey through the real API and database.

`make setup` downloads the browser for these tests. Set `CHROMIUM_PATH` to use an
installed Chrome or Chromium instead. The rules live in `.scaffold/web/`. Record an
exception for one file, or a package outside the approved stack, in
`web/exceptions.json` with the reason. A production build needs `VITE_API_URL`.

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
Run `make contracts` after deploying changes to a view or command in `api`. Review the
generated TypeScript in `web/src/shared/api/generated.ts`, including its non-null
assumptions. Commands appear if app_anon or app_member may call them. List your own
browser roles in `tools/contracts.sql`.

## Change who can access data

API commands run as `app_member_command` or `app_dispatcher_command`. These roles own
no tables, so row-level security applies inside the commands too. Every approval
event goes through `app.transition_approval`, which checks the assignment. Run
`make access` after changing roles, grants, policies or functions, then review
the difference in `database/access.txt`. CI fails if you skip it.

A function or view that lends a command its owner's rights is not limited by row-level
security. CI refuses one until its comment says why it is safe. `database/access.txt`
prints that reason for the reviewer. CI also asks for a test per view and command that
names who it turns away, such as `api.review refuses a wrong tenant`.

## Limit slow requests

One slow query can hold every API connection. `database/init/00-roles.sql` therefore
limits each role: 2 seconds for anonymous requests and 5 for signed-in ones, with less for
waiting on a lock. PostgREST answers HTTP 500 when it cancels a request, and nothing
changes. Migrations wait at most 3 seconds for a lock, because every later request on that
table waits behind them. If `make db-deploy` stops on a lock timeout, run it again.

The same script sets up Cloud SQL, so production gets the same limits. They limit the time of each request, not the number of requests. Put a proxy
with a rate limit in front of PostgREST before you open it to the internet.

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
The worker logs api.delivery_metrics() every minute, and [the alerts](infra/README.md#when-an-alert-arrives)
watch recently_failed and oldest_seconds. To pause sending while the rest of the product keeps
working, run this as app_migrator. Jobs wait in the queue until you turn it on again:

```sql
UPDATE app.feature SET enabled = false WHERE name = 'deliveries';
```

Correlate worker JSON logs by job with app.delivery_attempt.
A null status on a closed attempt indicates lease expiry. Reconcile with provider records
before manual recovery. The rollback refuses to discard assignments or notification history.

## Diagnose a workflow

From a generated project root with the updated CLI and `make up` running, use:

```sh
scaffold health --json
scaffold failures --json
scaffold inspect approval --json
scaffold trace --machine 123 --shard 1 --json
```

Start with health, then use a failures row's exact machine and shard in trace.
IDs are decimal strings to preserve bigint precision. The commands write one
JSON document to stdout. Query errors exit nonzero. A missing machine returns
`found: false`. Bare `scaffold inspect` retains the developer schema report.

- Health counts distinct machines with an open non-final state. Delivery
  counters describe the current database, including lifetime failed and sent
  totals. Ready excludes pending retries whose backoff has not elapsed.
- Inspect groups observed visits by version and state. Duration means exclude
  open visits. A final state can remain open without representing pending work.
- Failures returns up to 100 failed jobs ordered by creation time. Trace returns
  the newest 100 entries per history with a truncation flag. State and event
  timestamps can tie. The histories show committed operations only.
- Follow delivery_id into worker JSON logs and X-Correlation-ID on provider and
  acknowledgment requests. This ID survives retries. Provider latency and
  acknowledgment latency are separate. A missing acknowledgment leaves the
  provider effect uncertain. HTTP status 0 means a transport failure.
  Gateway request IDs cover individual gateway calls. Browser requests to
  PostgREST bypass the gateway.

The JSON commands use the local Docker socket and the app_observer database
login with read-only transactions and a five-second statement timeout. These
are cross-tenant operator diagnostics. Never expose the observability schema
through PostgREST or grant this role to an API identity. Workflow and event
names must not contain customer data. Views omit payloads, assignments,
request keys and lease tokens. Production operators should use approved
read-only connections and the same SQL projections. Review query costs on
large datasets before polling, since aggregates read historical data.
