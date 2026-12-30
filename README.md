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

Consider the [approval example](starter/database/schema/app/approval.sql).
A reviewer sends an `approve` event with a request key. The database looks the event up
in the statechart, which `make charts-generate` turns from a standard SCXML file into plain
rows. An approval can move from `pending` to `approved`, and `approved` is final.

Recording the event is the only way to move the approval. The command role can insert an
event and nothing else. [Shared triggers](starter/database/schema/workflow/attach.sql) lock the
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
  exclude PostgreSQL internals, extension members and Sqitch. Keep product
  objects in their own schemas.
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
- [database/schema](starter/database/schema) holds one current file per table, view and
  function, so people and agents never rebuild the present from migration history.
  `make migration` writes the Sqitch change from an edited file. CI builds one database from
  the files and one from the migrations and fails if anything differs, including owners,
  grants and access rules.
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
installs its own files.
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

The shared checks expect the starter's roles and permissions. Take them from
`starter/database/init/00-roles.sql` and compare the grants. To list yours, copy the
`access` target from `starter/Makefile` and review the `database/access.txt` it writes.
Tests under `database/test/ci/` run only in the disposable stack and can commit changes.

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
