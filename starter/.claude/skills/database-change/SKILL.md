---
name: database-change
description: Add or change database permissions, lifecycles, and PostgREST endpoints.
---

Read the project decisions and shared engineering rules. Inspect the current
files in `database/schema` and the tests. Those files say what exists today, so do not
piece it together from migrations. With `make up` running, `make explore-json` prints statecharts
and access too, so select the part you need. Edit or add the schema files, then run
`make migration NAME=what_changed` to write the Sqitch change. Read all three scripts and
act on each hazard. Use the approvals example for role grants, RLS, API
views, and SQLSTATE errors. Include a pgTAP test for each caller role and an
accepted and refused transition for lifecycle changes. Describe new tables, views
and commands with COMMENT ON. Give new
commands a command role as owner, never app_owner, and test that a wrong user
is refused. For a new lifecycle, follow "Add a workflow" in README.md. Run `make access` and `make contracts` and check their diffs. Run `make ci` locally
to check a freshly deployed schema and prove the revert.
