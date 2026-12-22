# Product Scaffold

A versioned starting point for database-first products built with coding
agents. The example combines PostgreSQL 18, PostgREST, Sqitch, pgTAP,
pg_statecharts, Go, React and TypeScript. GitHub Actions runs the same checks
as a local project. The Terraform starter includes a Cloud Run gateway with
a dedicated runtime identity and Secret Manager references.

## Create a project

From this repository, run the following with Git and Python 3.9+.
The generated app also needs Docker Compose v2, GNU Make, Node 22.12+ with
npm, and Go 1.26 or newer. Terraform is needed for infrastructure validation.

```sh
python3 scaffold.py new ../my-product v0.1.0
cd ../my-product
make setup
make ci
make up
make web-dev
```

Vite prints the browser URL. The approvals page reads an anonymous sample
through PostgREST. Reviewers are exercised in pgTAP, with no reviewer
credentials exposed in the example. `make ci` uses a separate Compose
project and cleans it up. `make down` stops your development stack.
For the Go HTTP service, run `make go-dev` in another terminal.

## Adopt in an existing project

From the existing project's root, on a regular Git branch:

```sh
python3 /path/to/product-scaffold/scaffold.py adopt . v0.1.0
git add -- .scaffold scaffold.lock
git diff --cached
```

Adoption adds the shared files under `.scaffold/` and records the release.
Review the diff and wire in the pieces you want to use. For example, point
your existing `AGENTS.md` at `.scaffold/agent/engineering.md`. The starter's
Makefile, example migrations, workflow configuration, and application code
are copied only when creating a new project.

## Choose when to update

Fetch tags in the scaffold checkout with `git fetch --tags`. In your product,
switch to a branch and run the updater with the release you want to adopt:

```sh
git switch -c scaffold-upgrade
python3 /path/to/product-scaffold/scaffold.py update . <release-tag>
git add -- .scaffold scaffold.lock
git diff --cached
```

The lock holds the selected commit and fingerprints for the shared files.
An upgrade applies upstream additions, removals, and changes when they
match the installed baseline. It preserves local edits to files the release
leaves alone. If a local change overlaps an upstream change, the command
reports the paths before writing anything. Move your customization into a
product file or use `--keep .scaffold/path/to/file` to take ownership of that
shared file permanently. Once you've reviewed the diff, run your usual CI
and merge when you are ready.

The first release covers local development, database checks, starter CI and
the agent harness, plus an independently usable Cloud Run module. Production
identity, state backends, the Cloud SQL and PostgREST deployment, and release
approvals are configured in the adopting product.

## Contribute

Product teams send reusable improvements to the scaffold through an upstream
PR, then adopt the tagged release in a separate product PR. For changes to
starter files, explain how existing products can adopt the improvement.
The shared agent instructions spell out the process.
[Engineering rules](managed/.scaffold/agent/engineering.md#improve-the-scaffold-upstream)

Run `python3 -m unittest discover -s tests` from a committed checkout. The
tests create two local release tags in a temporary clone and prove creation,
adoption, updates, and preservation of local edits. For a release, also
generate a product and run `make setup ci tf-check`. Use a new tag for each
release and leave published tags in place.

Apache-2.0. The vendored pg_statecharts SQL carries its upstream MIT license.
