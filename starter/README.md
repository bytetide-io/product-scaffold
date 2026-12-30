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

Run `make explore` and open the link it prints. It deploys pending changes to the
development database and shows two linked views, read again on each reload:

- **Database:** tables, views and foreign keys, with who can reach each one, which rows
  they get and which commands use it.
- **Statecharts:** every version, deployed or only a file, with the number of items in each
  state, the commands that send its events and the roles that may call them.

Links marked *inferred* are read from a function's text, which misses dynamic SQL and names
without a schema. Descriptions come from `COMMENT ON` in your migrations.

`make explore-json` prints the same for scripts and agents, without starting or migrating
the database. Both read definitions and counts, never row contents, and the page only
answers on this computer. Set `EXPLORE_PORT` if 4400 is taken. Infrastructure is not shown.
Read [infra/](infra/README.md) for that.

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
CI checks the deployed states and transitions against SCXML. Use a visual SCXML editor
for layout or open the generated Markdown on GitHub. States, substates, parallel states,
finals and single-event transitions with simple identifiers are supported. Guards, timers,
executable content and editor metadata fail validation. Keep layout metadata out of the
source file.

Use substates when several steps share an event. Here `withdraw` works from both steps,
and the review ends in `approved` once a substate reaches `signed`:

```xml
<state id="review" initial="checking">
  <transition event="withdraw" target="withdrawn"/>
  <transition event="done.state.review" target="approved"/>
  <state id="checking"><transition event="pass" target="signing"/></state>
  <state id="signing"><transition event="sign" target="signed"/></state>
  <final id="signed"/>
</state>
```

The rules, which `make charts-validate` checks and explains:

- A state with substates names the first one in `initial`.
- Transitions connect states with the same parent. An event that leaves the whole group goes on the group.
- An event name cannot repeat inside a state that already accepts it, and cannot be `done` or `error`.
- Every state can be reached from the start.

Use a parallel state when people work on the same item independently. Here legal and
finance can finish in any order, and the item is approved once both have:

```xml
<parallel id="checks">
  <transition event="withdraw" target="withdrawn"/>
  <transition event="done.state.checks" target="approved"/>
  <state id="legal" initial="legal_open">
    <state id="legal_open"><transition event="legal_pass" target="legal_done"/></state>
    <final id="legal_done"/>
  </state>
  <state id="finance" initial="finance_open">
    <state id="finance_open"><transition event="finance_pass" target="finance_done"/></state>
    <final id="finance_done"/>
  </state>
</parallel>
```

- A parallel state has at least two parts, each a state with steps of its own. All parts start at once.
- An event moves every part that accepts it. Put it on a step inside a part, or on the
  parallel state to leave all parts. A part itself has no transitions.
- A chart can reach at most 500 combinations. Parts that never wait for each other belong in separate workflows.

The generator resolves groups and parallel parts, so an item always has one stored state.
That is the innermost state, or the active ones joined in chart order, such as
`legal_done+finance_open`. Never take that name apart. Ask whether one part holds:

```sql
'legal_done' = ANY (workflow.active_states('contract', version, state))
```

Events of one item wait for each other, so two people who finish the last two parts at the
same moment both succeed and the item is approved once. The chart does not say who may
send which event. If only finance may send `finance_pass`, check that in the command.

1. Add a new version under charts/NAME-X.Y.Z.scxml. Keep earlier versions intact.
2. Run `make charts-validate charts-preview` and open the printed HTML file to step through events offline.
3. Run `make charts-generate` to write diagrams, SQL assertions and new Sqitch scripts.
   Append the printed change name to database/sqitch.plan with dependencies and author.
   New items use the highest version. Existing items stay on theirs. Test new events and permissions.
4. Run `make charts-check` and `make ci`. CI verifies both generated artifacts and
   deployed state. Rolling back a version fails while an item, its history or an upgrade uses it.

To move running items to the new version, say in a new Sqitch change where each old state
continues. An upgrade is an event like any other, so the history shows it. Users cannot send it:

```sql
SET LOCAL ROLE app_owner;
INSERT INTO workflow.transition(workflow, version, from_state, event, to_version, to_state) VALUES
  ('approval', '1.0.0', 'pending', 'upgrade.2.0.0', '2.0.0', 'checking');
INSERT INTO app.approval_event(item_id, request_key, event)
SELECT id, gen_random_uuid(), 'upgrade.2.0.0' FROM (
  SELECT id FROM app.approval WHERE (version, state) = ('1.0.0', 'pending') FOR UPDATE
) running;
```

`FOR UPDATE` skips items that someone moves in the meantime. Finished items can stay on the old version. Do a large table in batches, because each item
stays locked until its transaction ends.

## Change the database

`database/schema` holds one file per table, view and function, as it is today. A table's
file has its columns, indexes, access rules and grants. Read and edit these files. Sqitch
migrations only record how existing databases get there.

1. Edit the file, or add one at `database/schema/SCHEMA/NAME.sql`. Write it as if creating
   the object now, and name each object and role. Files are read in no particular order. A command starts with `SET ROLE` and the role it
   runs as. New schemas and their grants go in `schemas.sql`.
2. Run `make migration NAME=add_due_date`. [sqiff](https://github.com/kronor-io/sqiff)
   drafts the SQL, and the scaffold adds the owners and column grants that sqiff leaves
   out. It then runs the scripts on scratch databases, never on your development database.
3. Read the new files in `database/deploy` and `database/revert`. Each `hazard:` line says
   what could go wrong. Add what only you know, such as how to fill a new required column.
   What the tool could not do is written there as `FINISH BY HAND`. Expect that for a new
   return type of a function, a generated column, partitions, default privileges, and for
   removing an enum value or an attribute of a type. PostgreSQL cannot undo a new enum value.
4. Run `make up`, then `make schema-check`. `make ci` runs the same check, so it also
   covers what you finish by hand.

The check compares tables, columns, constraints, indexes, policies, triggers, rules, views,
functions, types, sequences, comments, owners and grants. For rare kinds such as
publications, operators and text search it only sees that they exist. Roles and their limits
live in `database/init/00-roles.sql`, not here.

A renamed column looks like a deleted one, so nothing is written until you add
`RENAME=app.approval.title:headline`, or `DROP=yes` if the data should go. Conversions that
can round or cut values, such as a time to a date or `007` to a number, need `DROP=yes` too. Shortening
text stops with an error if a value does not fit, except for spaces at its end. A step that cannot share a transaction, such
as building an index while people keep writing, becomes a second change, `add_due_date_2`,
and what deletes data comes last. If a deployment fails halfway, the changes before the
failed one stay. Fix the cause and deploy again. Rows are not part of the schema. Write them in a migration.

## Add a workflow

Copy `approval.sql` and `approval_event.sql` in `database/schema/app`,
change the fixed workflow name in both, keep `ON DELETE CASCADE`, and call `workflow.attach`. It refuses tables without
the right foreign keys. Then:

- Write the policies. Both tables need one that lets their owner see every row. The item policy for the command role decides who may send events. Give
  the caller's own role a wider one if some people may only look. If an event needs a stricter
  check, such as a second approver, put it in the command. Give the event table a policy
  that follows the item, as `event_assigned` does.
- Give a new command role `USAGE` on `workflow`, a policy and `SELECT` on `workflow.transition`,
  and only the grants that app_member_command has.
- A command is one insert and one select, as in `api.review`. Side effects such as a
  notification start from an AFTER trigger on the event table. PostgreSQL runs triggers by name, so begin the
  name with a letter to run after the item has moved.
- To erase an item, first delete what else points to it, such as its assignment, and its rows
  in `app.job`, which no foreign key protects.
  Then delete the item, which takes its history along. History cannot be edited or deleted alone.
- Add the workflow to `observability.items` and `observability.item_events`.
- Run `make migration NAME=add_workflow_name` as above.

After `make up`, use `make inspect` for commands, grants, transitions, jobs and tests.
Use `make schema > /tmp/current.sql` to inspect the effective app and API schemas.
Run `make contracts` after deploying changes to a view or command in `api`. Review the
generated TypeScript in `web/src/shared/api/generated.ts`, including its non-null
assumptions. Commands appear if app_anon or app_member may call them. List your own
browser roles in `tools/contracts.sql`.

## Change who can access data

API commands run as `app_member_command`, and the worker's as `app_worker_command`. These
roles own no tables, so row-level security applies inside the commands too. The policies on
`app.assignment` and `app.approval` decide who may see an approval and send it events. Run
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

## Run background jobs

Anything that takes seconds or calls another service is a job. SQL queues it in the same
transaction as the change that needs it, so you never get one without the other. The worker
looks for due jobs every 20 milliseconds, does them and reports back. PostgreSQL decides
what happens next.

The sample job tells a provider about each approval. To try it, run
`PROVIDER_URL=http://127.0.0.1:9000 make worker` with something listening there.
PROVIDER_TOKEN is optional. Use HTTPS outside loopback.

### Add a background job

Follow `database/deploy/approval_notification.sql`. Write the trigger and its function in
`database/schema`, run `make migration`, then add the rows from step 1 to the new change,
and their removal to its revert script:

1. Add a switch and the kind. The defaults run 10 at once per worker, allow five attempts of
   up to 10 minutes each, and keep finished jobs for 30 days.

   ```sql
   INSERT INTO app.feature (name, enabled, purpose) VALUES ('invoice_pdf', true, 'Make a PDF of each invoice.');
   INSERT INTO app.job_kind (kind, slots, time_limit) VALUES ('invoice_pdf', 4, '30 minutes');
   ```
2. Queue it from a trigger or a private function that runs as the table owner:

   ```sql
   INSERT INTO app.job (kind, item_id, request_key) VALUES ('invoice_pdf', NEW.id, NEW.request_key);
   ```

   The same kind, item and request key are accepted once. Set `due_at` to start later. Put
   references in `payload`, not personal data, because jobs outlive what they are about.
3. Add a handler to the map in `go/cmd/worker/main.go`. It returns an HTTP status, also when no
   HTTP is involved:

   | Status | Means | Then |
   |---|---|---|
   | 200 to 299 | Done | The result is stored |
   | 0, 408, 429, 500 and up | Try again | After 10 seconds, then twice as long each time, up to an hour |
   | Anything else, such as 422 | Trying again cannot help | The job fails |

4. If the job brings back a result, check and use it in an AFTER UPDATE trigger on `app.job`
   for that kind, when its status becomes `done`. It commits together with the job. If it raises
   an error, the job fails and nothing is stored.
5. Test in SQL that the right change queues the job once, and that a wrong result is refused.

**A job can run twice.** A worker can die after the work is done and before it reports. The
job's ID stays the same on every try, so pass it on as an idempotency key. Do not
automatically replay an operation that is not repeatable without reconciliation.

### Limits and pausing

Limits live in `app.job_kind` and take effect at once. Each kind has its own slots, so
a backlog of slow jobs never holds up another kind. A worker renews its lease while it works, so a
job may run for hours if `time_limit` allows it. When a worker dies, another takes over
within the lease, 30 seconds by default. At shutdown a worker gives its jobs 8 seconds,
then hands them back, which counts as an attempt.

To pause one kind while the rest keeps working, run this as app_migrator. Its jobs wait
until you turn it on again:

```sql
UPDATE app.feature SET enabled = false WHERE name = 'approval_notification';
```

To do more at once, raise `slots` or run more workers. Each worker holds up to 5
database connections.

The worker signs in to PostgreSQL directly as `app_worker`. That login can call the
commands in the `worker` schema and read no table. They are not reachable over HTTP.

The worker logs worker.metrics() every minute, and [the alerts](infra/README.md#when-an-alert-arrives)
watch recently_failed and oldest_seconds. Match its log lines with `app.job_attempt` by job. A
closed attempt without a status means the lease ran out. Compare with the
provider's records before manual recovery. The rollback refuses to discard job history.

## Sign in to the API

PostgREST accepts signed JWTs when PGRST_JWT_SECRET is set before starting the API.
Use a dedicated issuer for this API. Only trusted issuers may choose role, sub and tenant.
An app_member calls POST /rpc/review with p_id, p_event and p_request_key.
An administrator must first assign that approval in app.assignment to the matching
tenant UUID and subject. Public samples remain public.
Never grant a command role or app_worker to the authenticator.

## Diagnose a workflow

From a generated project root with the updated CLI and `make up` running, use:

```sh
scaffold health --json
scaffold failures --json
scaffold inspect approval --json
scaffold trace --item 00000000-0000-0000-0000-000000000000 --json
```

Start with health, then use the item from a failures row in trace. The commands write one
JSON document to stdout. Query errors exit nonzero. A missing item returns
`found: false`. Bare `scaffold inspect` retains the developer schema report.

- Health counts items that have not reached a final state. Job
  counters cover open jobs and every failed one. Finished jobs are left out. Ready excludes pending retries whose backoff has not elapsed.
- Inspect groups observed visits by version and state. Duration means exclude
  open visits. A final state can remain open without representing pending work.
- Failures returns up to 100 failed jobs ordered by creation time. Trace returns
  the newest 100 entries per history with a truncation flag. State and event
  timestamps can tie, so order events by seq. The histories show committed operations only.
- Follow job_id into worker JSON logs and X-Correlation-ID on provider
  requests. This ID survives retries. run_ms is the work and ack_ms the report
  to the database. A missing report leaves the provider effect uncertain.
  Status 0 means that nobody answered.
  Gateway request IDs cover individual gateway calls. Browser requests to
  PostgREST bypass the gateway.

The JSON commands use the local Docker socket and the app_observer database
login with read-only transactions and a five-second statement timeout. These
are cross-tenant operator diagnostics. Never expose the observability schema
through PostgREST or grant this role to an API identity. Workflow and event
names must not contain customer data. Views omit payloads, results, assignments,
request keys and lease tokens. Production operators should use approved
read-only connections and the same SQL projections. Review query costs on
large datasets before polling, since aggregates read historical data.
