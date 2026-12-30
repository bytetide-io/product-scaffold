---
name: database-change
description: Add or change database permissions, lifecycles, and PostgREST endpoints.
---

Read the project decisions and shared engineering rules. Inspect the current
schema and tests. With `make up` running, `make explore-json` prints the whole structure, access
and statecharts, so select the part you need. Append a Sqitch change to the plan, with matching deploy,
revert, and verify files. Use the approvals example for role grants, RLS, API
views, and SQLSTATE errors. Include a pgTAP test for each caller role and an
accepted and refused transition for lifecycle changes. Describe new tables, views
and commands with COMMENT ON. Give new
commands a command role as owner, never app_owner, and test that a wrong user
is refused. For a new lifecycle, follow "Add a workflow" in README.md. Run `make access` and `make contracts` and check their diffs. Run `make ci` locally
to check a freshly deployed schema and prove the revert.
