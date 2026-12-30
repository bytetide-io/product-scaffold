# Product Scaffold

**We believe database-centric development and explicit statecharts give
AI coding agents a stronger foundation for building reliable software.**

Product Scaffold puts that belief into practice. PostgreSQL enforces what
must always be true about the data. Statecharts define which events can
move a workflow from one state to another. Each new project starts with a
working example and automated checks that developers and agents can extend.

## Why this matters for agentic coding

Imagine asking an agent to add bulk approval to a product. The existing
screen hides the Approve button after a decision. Will the agent notice
that rule when it writes a background job that never loads the screen?

With the rule encoded in a statechart and enforced by PostgreSQL, the agent
can inspect the allowed transitions and reuse the same approval command.
Even if it overlooks the rule, the database refuses a second approval.

**Our goal is to reduce how much of the codebase a developer or agent must
hold in mind to make a safe change.** The architecture should protect
established rules as features, teams and AI models change.

## Six design principles

1. **Database-centric architecture.** PostgreSQL decides: permissions, rules
   and state changes live there. PostgREST exposes views and commands. React
   collects input and presents results. Reserve Go for external calls and for
   heavy or long work that would hold up the database.
2. **Explicit statecharts.** When business rules or people decide the next
   step, define which events each state accepts and where they lead. Internal
   mechanics such as delivery retries can use a constrained status column.
3. **Context efficiency.** Keep a domain's rules easy to find from its
   commands and tests. Link to the schema or statechart instead of copying
   it into a second specification that can drift.
4. **Agent autonomy.** Let agents choose how to explore, plan and implement.
   Ask when the evidence leaves a consequential business decision open.
   For bulk approval, should one invalid item cancel the entire batch?
5. **Deterministic verification.** Turn agreed behavior into repeatable
   checks. Test refused operations and retries alongside successful ones.
6. **Architectural simplicity.** Start with the smallest change that meets
   the requirement. Introduce a shared abstraction when real uses show
   what it needs to handle.

## Where logic belongs

Can a caller skip the browser and Go service, call the command directly and
still get the right decision? Test that in SQL. Permissions, validation,
everyday calculations, state transitions and retry decisions must hold for every caller.

For example, if approval requires an email, PostgreSQL records the approval
and queues the email in the same transaction. After commit, Go calls the mail
provider and passes the outcome to a database command. PostgreSQL decides
whether to retry. The Go worker needs no approval rules or table write grants.

Heavy calculation, large files and processes that wait for a deadline follow the
same path. SQL queues the job and checks the result, and the work itself runs in
a worker, so it cannot slow down everyone else's requests.

## Why statecharts belong in the database

Consider the [approval example](starter/database/deploy/approval.sql).
A reviewer sends an `approve` event with a request key. The database looks the event up
in the statechart, which `make charts-generate` turns from a standard SCXML file into plain
rows. An approval can move from `pending` to `approved`, and `approved` is final.

Recording the event is the only way to move the approval. The command role can insert an
event and nothing else. [Shared triggers](starter/database/deploy/workflow.sql) lock the
approval, check that the caller may see it, look up the transition and move it. Even the
table owner cannot change the state without an event, or edit the history. Erasing
an item erases its history too.
[Tests](starter/database/test/workflow.sql) try to get around each of these.

Suppose the database commits the approval but the client loses the response.
The reviewer can retry with the same key and get the first result without applying
the event twice, even after later events. A fresh attempt to approve the same item is
refused. A [concurrency test](starter/database/test/ci/approval_concurrency.sql) holds
one transaction open while a retry and a second approval wait for its lock.

A running item stays on its version of the chart until a migration moves it, which is
one more recorded event. Charts can group steps into substates and run several parts in
parallel, such as a legal and a finance check. Timers and actions on entry are not supported.

For a new workflow, start by deciding who can send each event, which states
accept it, and what a retry should do. Those decisions become the
statechart, permissions and tests that guide the implementation.

## How the harness keeps the architecture consistent

The [engineering rules](managed/.scaffold/agent/engineering.md) explain
how to work in the project. Automated checks catch mistakes even when an
agent misses an instruction.

- The Claude edit hook blocks edits to local `.env` files and migration scripts
  already on the main branch. Pull request CI independently checks that
  existing migrations and Sqitch plan entries stay intact.
- The merge hook blocks `gh pr merge` and the `gh api` merge call unless every
  check on the PR's head is green and the newest review comment naming that
  commit passed. A merge must name that commit, so GitHub refuses it if the
  head moves. A merge it cannot parse is blocked too. It guides agents. It does
  not see merges made on GitHub, through other tools or hidden in variables and
  files, and it trusts anyone who can comment on the PR. Keep the main branch
  protected as well.
- [Shared pgTAP checks](managed/.scaffold/db/guardrails.sql) inspect the
  database for missing row-level security, tables exposed through the API
  schema, and functions that anyone can execute. Privileged API commands must
  run as roles that own no tables, so row-level security still limits a command
  that forgot its own check. A private function or view that lends a command its
  owner's rights fails until its comment records why that is safe, and so does such a trigger function. They also check
  whether API roles can access private schemas or write directly to tables or views,
  and whether each API role limits how long a query may run and wait for a lock.
  New product schemas are discovered automatically. The RLS and function checks
  exclude PostgreSQL internals, extension members, Sqitch and pg_statecharts. Keep product objects in their own schemas.
- [database/access.txt](starter/database/access.txt) records the database
  owner and every role, grant, policy and callable function. CI fails when the database differs, so a new
  way to reach data always appears as a line in the PR. Row-level security
  and this record cover different mistakes. A person still has to judge
  whether a recorded permission is right.
- CI compares the shared files with `scaffold.lock`, using the checker from the
  base branch. It refuses edited files and a lock rewritten to match them.
  Upgrades and `--keep` overrides produce a warning to confirm. A PR can still
  edit its own workflow file, so protect the main branch and require a code
  owner's review for `.github/`, `scaffold.lock` and `database/access.txt`.
- [Frontend rules](managed/.scaffold/agent/frontend.md) load only when an agent works
  in `web/`. `make web-check` enforces the approved stack, import directions between
  features, generated API contracts, design tokens, translated text and strict types, and
  runs browser tests with accessibility checks. Its messages say what to do instead.
  Inline disable comments have no effect. Exceptions are lines in
  `web/exceptions.json` that a reviewer sees.
- `make setup` turns on a [pre-commit hook](starter/.githooks/pre-commit) that runs
  the checks which need no database or browser. `make audit` fails CI when code
  we ship or call has a known serious vulnerability.
- `make ci` deploys, reverts and redeploys migrations in a disposable
  environment, then exercises the database, the HTTP API and one browser journey. Product teams add
  tests for the business rules only they can define.

### When to add a guardrail

Start with a concrete failure and its consequences. If the problem is an
ambiguous requirement, clarify it with the person who owns the decision.
If a rule must hold for every caller, enforce it in the database. If the
problem is a regression, add a focused test.

Reserve a new hook for a meaningful mistake that simpler measures have
failed to prevent. It should detect the mistake reliably, explain how to
fix it and rarely interrupt valid work. Keep the check independent of the
agent's planning process so different tools can reuse it.

## How projects improve together

Each product owns its application code and migrations. Shared tooling and
checks live in `.scaffold/` and are pinned by `scaffold.lock`. When one team
finds a mistake that could recur elsewhere, it can contribute a regression
check here. New projects inherit that check from the next release. Existing
teams can review and adopt it on their own schedule.

## Create a project

From the folder that holds your projects, on macOS or Linux with Git and Go 1.26+:

```sh
curl -fsSL https://raw.githubusercontent.com/bytetide-io/product-scaffold/main/new.sh | sh -s -- my-product "a booking system for climbing gyms"
```

[new.sh](new.sh) installs the newest release in `my-product`, makes the first commit
and opens Claude Code on `/new-project` with your idea. The idea is optional.
Without Claude Code or a terminal, it prints the next steps instead. Set
`SCAFFOLD_VERSION=v0.2.0` before `sh` to choose a release.

The [planning skill](starter/.claude/skills/new-project/SKILL.md)
works through the problem, rules, permissions, user experience and first slice with
you, and holds back product code until you approve `docs/plan.md`.

The generated app also needs Docker Compose v2, GNU Make, Node 22.13+ with
npm. Terraform is needed for infrastructure validation. To run the sample:

```sh
cd my-product
make setup
make ci
make up
make web-dev
```

Vite prints the browser URL. The approvals page reads an anonymous sample
through PostgREST. Run `make dev-session` in another terminal and open its link
to sign in as a sample reviewer with an approval to decide. Both `make ci` and `make db-roundtrip`
create their own disposable Compose project, even when you pass a project
name to Make. `make down` stops your development stack.
For the Go HTTP service, run `make go-dev` in another terminal.

Run `make explore` to browse the tables, commands, permissions and statecharts
of the running database. The [starter guide](starter/README.md#explore-the-software) explains the views.

## Adopt in an existing project

Adopting and updating use the CLI, built from a checkout of this repository with Go 1.26+:

```sh
export SCAFFOLD_SOURCE="$PWD"
go -C managed/.scaffold/cli build -o "$SCAFFOLD_SOURCE/scaffold" .
```

The CLI reads tags from `SCAFFOLD_SOURCE` or the current directory if unset.
Replace `<release-tag>` with a published tag from `git tag --list`. Each tag
installs its own files. Tags through v0.1.1 still include Python tooling.
Then run from the existing project's root, on a regular Git branch:

```sh
"$SCAFFOLD_SOURCE/scaffold" adopt . <release-tag>
git add -- .scaffold scaffold.lock
git diff --cached
```

Adoption adds the shared files under `.scaffold/` and records the release.
Review the diff and wire in the pieces you want to use. For example, point
your existing `AGENTS.md` at `.scaffold/agent/engineering.md`. The starter's
Makefile, example migrations, workflow configuration, and application code
are copied only when creating a new project.

When upgrading, check grants for roles with `USAGE` on `api`, including
inherited and column grants. Route writes through commands before revoking
direct access. Projects still using the original approval example can append
the `approval_result` and `approval_chart` Sqitch changes in order and copy
their tests, both from v0.3.0. Check that every approval has a distinct machine on shard 1
using an `approval` chart and that all state rows match their machines'
chart IDs. The chart migration validates existing data and adds unique
indexes on engine tables. Schedule it with those locks in mind.

Remove the old `db-roundtrip` recipe and its `db-deploy` prerequisite
from the product Makefile. The shared `.scaffold/ci.mk` now owns the target.
Copy `database/test/ci/approval_concurrency.sql` if you retain the example.
Tests under `database/test/ci/` run only in the disposable stack and can commit
changes. The concurrency test uses the PostgreSQL dblink extension there.

## Choose when to update

Fetch tags in the scaffold checkout with `git fetch --tags`. In your product,
switch to a branch and run the updater with the release you want to adopt:

```sh
git switch -c scaffold-upgrade
"$SCAFFOLD_SOURCE/scaffold" update . <release-tag>
git add -- .scaffold scaffold.lock
git diff --cached
```

The lock holds the selected commit and fingerprints for the shared files.
An upgrade applies upstream additions, removals, and changes when they
match the installed baseline. It preserves local edits to files the release
leaves alone. If a local change overlaps an upstream change, the command
reports the paths before writing anything. Move your customization into a
product file or use `--keep .scaffold/path/to/file` to take ownership of that
shared file permanently. During adoption, `--keep` requires an existing local
file. The `new` command always installs the complete release. Once you've
reviewed the diff, run your usual CI and merge when you are ready.

The scaffold covers local development, database checks, starter CI, the agent
harness, and Terraform for the database, its migrations, the API, the worker and
their alerts. Identity, the Terraform state backend, web hosting and release
approvals are configured in the adopting product. The Terraform is validated and
planned against a stand-in in CI. It has not yet run against Google Cloud.

## Run the harness

From a generated project root, the built CLI supports these commands.

- `scaffold inspect` shows the live approval schema, grants, workflows and delivery backlog after `make up`.
- `scaffold diagrams` generates an offline interactive preview for each SCXML file.
- `scaffold check` runs `make check` for Go and web checks.
- `scaffold test` runs `make ci` including the disposable database and API tests.
- `scaffold verify` compares the shared files with `scaffold.lock`.
- `scaffold verify BASE` also checks committed migrations, the Sqitch plan and the lock against a Git revision.
- `scaffold guard` reads a Claude hook event from stdin and exits 2 for blocked edits and merges.
- `scaffold api-test` checks the public fixture and private table using `API_URL`.

Use the full binary path above or put the binary on PATH. Generated projects
use their own pinned Go source for hooks and CI without installing a binary.

### Upgrade from the Python harness

In the same PR as the first Go update, port the hook in
`starter/.claude/settings.json`, the migration check in
`starter/.github/workflows/ci.yml`, and the check and api-test targets in
`starter/Makefile` from the selected tag. Copy the `/.local/` and
`/.chart-preview/` lines of `starter/.gitignore` too, because `.local/` holds
the local signing secret. The update removes the old managed scripts. Retire
`database/test_api.py` after moving any custom assertions to product tests.
The built-in API check assumes the starter approval fixture.
Run `make ci` and verify that editing a tracked migration is blocked.

## Contribute

Product teams send reusable improvements to the scaffold through an upstream
PR, then adopt the tagged release in a separate product PR. For changes to
starter files, explain how existing products can adopt the improvement.
The shared agent instructions spell out the process.
[Engineering rules](managed/.scaffold/agent/engineering.md#improve-the-scaffold-upstream)

Run `go -C managed/.scaffold/cli test -race ./...` from this checkout. The
tests create two local release tags in a temporary repository and prove creation,
adoption, updates, and preservation of local edits. For a release, generate a
fresh product and run `make setup`, `sh "$SCAFFOLD_SOURCE/tests/check-generated.sh"`
and `make tf-check` from its root. Run `sh "$SCAFFOLD_SOURCE/tests/check-cloud-database.sh"` there too. The script runs CI, checks that development
data survives both rollback targets and exercises the checks on new schemas.
Use a new tag for each release and leave published tags in place.

Apache-2.0.

## Approval reference and adoption

See the [rendered statechart](starter/charts/approval-1.0.0.md) and
[starter guide](starter/README.md#review-an-approval-change). The new reference
adds signed, assignment-scoped review, durable provider delivery, runtime response
checks, diagrams and a live schema inspector. Run the generated project's checks
against the candidate commit before tagging. A tag is required to distribute it.

Existing projects should adopt this in a dedicated upgrade PR. Take the shared
update, then port the starter Makefile, charts, tools, web dependencies and generated
contract, worker, Compose changes and tests together if retaining the example.
Before deploying delivery, provision app_member and app_dispatcher as NOLOGIN roles
and grant them to api_authenticator. Docker init scripts only run on new volumes.
Append the delivery change and its scripts. The new trigger queues future approvals only.
Review provider deduplication, tenant assignments, operating thresholds and the
[deployment checklist](starter/infra/README.md) before enabling the worker.

### Projects created with pg_statecharts

New projects keep their statecharts in plain tables. Projects up to v0.3.0 run on a vendored
copy of pg_statecharts. **Those keep working, and an update never changes their engine.** The
shared checks, `make explore` and `scaffold trace` support both.

- Keep your own `tools/charts.cjs`, `charts/*.sql` and diagnostics SQL. The new ones only
  write for the `workflow` schema.
- The starter files these upgrade notes tell you to copy for the old engine, such as
  `approval_state`, `authorization` and the approval tests, are in v0.3.0. To add the
  `safety` change, write the comments and the policy as the time limits section describes.
- Add new workflows on the engine you have. The new generator processes every file in
  `charts/`, so it would overwrite the checks of the old charts.
- No product had live data on the engine when this changed, so there is no script that moves
  existing items. A project without data worth keeping can start its database again from the
  new starter migrations.

### Upgrade to restricted command roles

The shared guardrails now reject SECURITY DEFINER functions in `api` that run
as a table owner, a superuser or a role with access to the statechart engine.
Existing products will fail this check until they move their commands, so plan
it as part of the upgrade PR.

1. Provision app_member_command and app_dispatcher_command as NOLOGIN roles.
   Never grant them to api_authenticator. For existing local volumes, run
   the two new statements from the starter's init script.
2. If you retain the approval example, append `approval_state` and `authorization`
   after `delivery`, with their scripts and tests. This removes
   `api.approval_event`, which had no assignment check. Call `api.review`.
   Otherwise follow the same pattern for your own commands.
   `approval_state` locks approvals while it fills the new column.
3. Port the Makefile targets, `.github/workflows/ci.yml`, tools and web files. Run
   `make access` and review the first `database/access.txt` line by line.
4. Restore any edited shared files, or record them with `--keep`.

### Upgrade to migrations without superuser rights

Managed PostgreSQL, such as Cloud SQL, gives migrations no superuser. The local
stack and CI now deploy as `app_migrator`, so a missing grant fails there first.
Tests still sign in as `postgres`.

1. Provision `app_migrator` as a login that owns the database and is a member of
   `app_owner` and every command role. Never grant it to api_authenticator.
   Copy the statements from the starter's init script, and point the target in
   `database/sqitch.conf` at it.
2. Recreate local volumes with `docker compose --env-file .scaffold/images.env
   down --volumes`, which deletes local data. Objects that `postgres` deployed
   keep that owner, and `app_migrator` cannot change them.
3. Run `make db-roundtrip` and fix what it reports in changes you have not
   deployed yet. A project created from `main` between v0.1.1 and this change
   also needs the new `authorization` deploy script and the new verify scripts
   of `delivery`, `authorization` and `observability`. For a deployed change,
   provision the role on the shared database first and move ownership with a
   reviewed one-time script.
4. Sign in to migrations as the database owner itself. The guardrails refuse
   any other role that can become it, whatever PostgREST's login is called,
   and any SECURITY DEFINER function it owns. Move those to an application
   role with `ALTER FUNCTION ... OWNER TO`, in a new change once deployed.
5. Run `make db-deploy access` and review the new owner and membership lines,
   including the `database: owner` line.

### Upgrade to reviewed owner rights and time limits

The shared checks now find three gaps that earlier releases let through. Existing
products will fail `make ci` until they close them, so do it in the upgrade PR.

1. A private function, trigger function or view that runs as a table owner, and that a
   command can use, skips row-level security. Check that each one the guardrail lists refuses the wrong
   caller, then add `Owner rights reviewed: ` and the reason to its `COMMENT` in a new
   change. If you retain the approval example, also rewrite its `approval_assigned` policy as
   `id = ANY (ARRAY(SELECT approval_id FROM app.assignment))`, so that lists use the index.
2. Each role that PostgREST switches to needs `statement_timeout` and `lock_timeout`, and
   the role that owns the database and runs migrations needs `lock_timeout`. Copy the
   `ALTER ROLE` lines from the starter's init script and run them on existing local
   volumes and on every shared database. Check your slowest requests against the limits
   first. A cancelled request gets HTTP 500.
3. Every view and command in `api` needs a database test whose name says who it turns
   away, such as `api.review refuses a wrong tenant`. `make refusal-tests` lists the
   missing ones while the development database runs.
4. Run `make access` and review the reasons it now prints.

### Upgrade to the merge guard

The shared CLI now also checks merges. Existing products turn it on themselves.

1. Copy the `Bash` hook, with its timeout, from `starter/.claude/settings.json`.
2. Copy the marker instructions at the end of `starter/.claude/agents/stack-reviewer.md`
   into your reviewer. Post its report as a comment on the PR.
3. Sign in `gh` with read access to pull requests, checks and commit statuses.
   The guard blocks when it cannot read them. It expects at least one passing
   GitHub Actions check.
4. Ask your agent to run `gh pr merge 1` and verify that it is blocked.
   Merges must name the repository and commit, as
   `gh pr merge NUMBER -R OWNER/REPO --squash --match-head-commit FULL_SHA`.

### Upgrade to the frontend checks

The update adds `.scaffold/web/`, the frontend rules and a `web-check` target.
Nothing runs until the product adopts them, so plan one PR for it.

1. Copy the dev dependencies and `overrides` from `starter/web/package.json`, and
   `tsconfig.json`, `eslint.config.js`, `exceptions.json`, `playwright.config.ts`,
   `vite.config.ts`, `CLAUDE.md`, `AGENTS.md` and `test/` from `starter/web/`.
   Copy the last two lines of `starter/.gitignore`.
2. Copy `starter/tools/contracts.sql` and `contracts.cjs`, list your browser roles
   and run `make contracts`. The output moved to `web/src/shared/api/generated.ts`
   and now includes commands.
3. Move the code into `src/app`, `src/features/<name>` and `src/shared`. Then work through
   what `make web-check` reports. Use `web/exceptions.json` for files you will fix later.
4. Port the `setup`, `check` and `ci-approval-api-test` targets from the starter Makefile.
   Adapt `test/journey.spec.ts` to your main journey.

### Upgrade to the cloud stack, switches and local checks

1. Copy `database/init/00-roles.sql` and `01-local.sql` over `00-local-roles.sql`, with your
   own roles, and the two password variables in `compose.yaml`. Recreate local volumes or
   leave them as they are. A project on pg_statecharts also needs `ltree`, which only the
   administrator may create on Cloud SQL. Add `CREATE EXTENSION IF NOT EXISTS ltree WITH
   SCHEMA public;` to `00-roles.sql` before its last line, and remove the lines that create
   and drop `ltree` from `deploy/core.sql` and `revert/core.sql`.
2. Append the `operations` change after `safety`, with its scripts and tests. New projects have
   it built into `feature` and `delivery`, so copy the separate change from
   [PR 17](https://github.com/bytetide-io/product-scaffold/pull/17/files).
   Skip `claim_delivery` if you changed yours, but keep `recently_failed` and `paused`
   in `delivery_metrics`, because the alerts read them. Take the worker's `report`.
3. Copy `database/Dockerfile`, `database/.dockerignore`, `infra/` and the `images`, `tf-check`
   and check targets of the Makefile. Existing Terraform roots can keep using the
   `cloud-run` module alone. The new `product` module creates a new database and
   does not import one.
4. Copy `.githooks/`, `docs/decisions/`, the `audit` step in `ci.yml` and
   `database/test/documentation.sql`, which fails until every table, view and API
   command has a comment.

### Add the planning skill

Copy `starter/.claude/skills/new-project/`, `starter/tools/plan.cjs` and
`starter/tools/plan.test.cjs`, with the `plan-check` target and the test line in
`check` from the starter Makefile. Existing products can use it to plan a large
new area. Leave the "not been planned yet" text out of their `CLAUDE.md`.

### Workflow diagnostics upgrade

[Read-only JSON commands](starter/README.md#diagnose-a-workflow) use the
existing states, events and outbox. No telemetry service is required.
Rebuild the CLI after updating. Products using the reference workflow should
copy the diagnostics SQL under starter/tools, append the observability Sqitch
change after authorization, and take its deploy, revert, verify and pgTAP scripts.
Provision app_observer before deployment. For existing local Docker volumes
apply only the new app_observer statements from the starter init script.
For production use a restricted NOLOGIN group with separately managed
operator access. Keep it separate from the API authenticator. Review log
consumers when upgrading the Go binaries, as worker job and status fields
are now delivery_id and provider_status, with provider_ms and ack_ms.
