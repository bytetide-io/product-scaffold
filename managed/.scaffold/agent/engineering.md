# Engineering rules

- Start with the relevant domain's existing commands, schema, statecharts
  and tests. Follow dependencies as needed. Choose your own tools and
  workflow, and resolve routine technical decisions independently.
- If available evidence leaves a decision that materially affects behavior,
  permissions or data integrity unresolved, ask a focused question before
  implementing that part. Never silently invent business rules. Capture
  confirmed behavior in the relevant tests.
- Prefer the simplest change that satisfies the requirement. Reuse existing
  patterns and avoid abstractions or dependencies for hypothetical needs.
- Decide in PostgreSQL. Authorization, validation, everyday calculations,
  eligibility, lifecycle transitions, deduplication and retry outcomes belong
  there. Prove behavior by calling SQL directly as the caller's role with no
  Go process or browser running.
- Compute outside PostgreSQL when the work would hold a connection or
  processor for seconds: heavy calculation, large files, model calls, and
  processes that wait hours for a deadline. Queue the job in SQL, do the work
  in a worker, and report the result to a command that checks it before
  storing it. The rule about who may ask and what counts as valid stays in SQL.
- Where `app.job` exists, use it for all background work, and follow "Add a
  background job" in the README. Queue the job in the transaction that needs it.
  Give each kind its own row in `app.job_kind` and its own switch. Any job can run
  twice, so make its effect repeatable with the job's ID. Never add a second
  queue, a timer in Go or a retry loop around a provider.
- The worker signs in to PostgreSQL as a role that can only call the commands in
  the `worker` schema. Never grant that role a table, a view or another schema.
- Expose reads as security-invoker views and writes as explicit functions in
  the PostgREST `api` schema. Keep tables in private schemas and require
  enabled and forced RLS on every application table. Grant callers only the
  reads needed by views and EXECUTE on their commands. Never grant them
  direct writes to tables or views, including individual columns.
- Run each SECURITY DEFINER command in `api` as a command role that owns no
  tables, such as app_member_command. Give that role the caller's row-level
  security policies and only the grants it needs. When a command must write
  protected data, call a private function that checks the caller's access
  itself. Such a function runs with a table owner's rights, so its comment must
  say what stops the wrong caller, starting with `Owner rights reviewed:`. Write
  that only after checking it. The reason appears in `database/access.txt`.
- Test that a wrong user, a wrong tenant and missing claims are refused. Name
  the test after the command, as `api.review refuses a wrong tenant`, or after
  the view, as `api.my_approvals hides ...`. `make ci` lists the missing ones.
- In a policy, compare with `id = ANY (ARRAY(SELECT ...))` instead of
  `id IN (SELECT ...)`. The first form uses the index. The second reads the
  whole table for every request.
- Give each role that PostgREST switches to a `statement_timeout` and a
  `lock_timeout` with ALTER ROLE, and the migration role a `lock_timeout`. If a
  migration times out waiting for a lock, deploy it again. Never remove the limit.
- Run `make access` after changing roles, grants, policies or functions, and
  explain each changed line of `database/access.txt` in the PR.
- Use a statechart when a business rule decides which step comes next, or when
  people send the events. Test accepted and refused events and access as each
  applicable role. A status column is enough for internal mechanics such as
  the job queue's leases and retries, if a CHECK lists its values, only
  its own commands can write it and tests cover the refused changes.
- Where the `workflow` schema exists, an item moves only when a command inserts into its
  event table. Give a new workflow an item table, an event table and one call to
  `workflow.attach`, as app.approval does. Grant a command role only INSERT on
  item_id, request_key and event. Never disable those triggers or copy them.
  Move running items to a new chart version in a migration, with `upgrade.X.Y.Z`
  transitions that a test follows for every state in use.
- Keep network side effects out of SQL
  transactions. Store outbox entries in the transaction and dispatch after
  commit. Use request keys for retryable events and money movement.
- Deploy migrations as a role that is not a superuser, as managed PostgreSQL
  does. Fix a permission error with the narrowest grant, never by deploying
  as postgres. Give each SECURITY DEFINER function an application role as
  owner, never the migration role. Check another role's access in a verify
  script by name, for example with has_function_privilege, instead of
  becoming that role.
- `database/schema` holds one current file per table, view and function. Read those
  files, never the migration history, to learn what exists. To change something, edit
  its file and run `make migration NAME=what_changed`, which writes the deploy, revert
  and verify scripts. Read them, act on each `hazard:` line, and add by hand what no
  tool can know, such as how to fill a new column. `make schema-check` fails when the
  files and the migrations differ. Fix the one that is wrong, never the check.
- Schema files hold structure only. Write rows, such as a feature switch, in a
  migration. A revert that would delete people's data must refuse, as approval's does.
- Keep merged migrations immutable. Make schema changes compatible with the running
  application before deploying new code.
- Use Go only for work PostgreSQL cannot or should not perform, such as
  external network calls, protocol handling, the long work above and tooling.
  Identify that constraint in the PR. For example, SQL queues a job,
  Go contacts the provider and reports the response to a command, and SQL
  decides whether to retry. Never mirror rules in a handler or worker.
- React collects input, calls PostgREST and renders results. Get permitted
  actions and derived values from SQL. The command must recheck permission
  and current state even when the UI offered the action. Before working in
  `web/`, read [the frontend rules](frontend.md). `make web-check` enforces them.
- Derive diagnostics from existing workflow and job records. Keep operator
  views private. Log stable correlation IDs and timings, never payloads,
  credentials, request keys or lease tokens.
- Describe each table, view and API command with COMMENT ON in the migration
  that creates it. Say why it exists. `make db-test` refuses a missing one.
- Keep settings and feature switches in the database. Add a row to
  `app.feature`, check it inside the command and show it in a view if a screen
  depends on it. A feature is finished when its switch is on and its owner has
  checked it in production. Then remove the switch.
- Report from views that already hold the calculation. Never repeat a rule in
  a report. Send heavy reporting to a read replica.
- Record a choice that is hard to reverse in `docs/decisions/`, with the
  alternative and the reason. Read the records there before changing direction.
- Fix a known defect before adding a feature, and add the check that would
  have caught it.
- Store times as timestamptz. Where money is needed, use integer minor units
  with an explicit currency. Load secrets from the environment or Secret
  Manager and keep them out of the repository and logs.
- Use one issue per PR. Run `make ci` on the proposed commit.
  Have an independent reviewer inspect that commit before merging, and post
  its report with the marker line as a PR comment. The merge guard refuses a
  merge until every check on the head is green and that review passed. Merge
  with `gh pr merge NUMBER -R OWNER/REPO --squash --match-head-commit FULL_SHA`,
  naming the reviewed commit. Never work around the guard. Review
  Terraform plans for deletion, replacement, or IAM changes before any apply.
  An apply with a new database image also runs its migrations.

## Improve the scaffold upstream

Files under `.scaffold/` must match the release in `scaffold.lock`. Never edit
either by hand to make a check pass. CI compares them.

If an improvement applies to another product using this stack, open a PR
against Product Scaffold first. This includes fixes to shared tooling,
architectural guardrails, agent instructions or hooks, CI, and reusable
infrastructure. Keep product requirements and product-specific fixes in the
product repository.

1. Reproduce and validate the improvement in the scaffold's starter or its
   checks. Explain what adopting projects gain and flag any upgrade steps.
2. After the scaffold PR merges, use a tagged release to prepare a separate
   product upgrade PR. Link the upstream PR and release, review the generated
   diff, and run the product's CI. Each product chooses when to merge it.
3. For an urgent product fix that cannot wait for a release, link an upstream
   PR or issue from the product PR. Replace the temporary fix through the
   normal upgrade once the upstream release is available.
