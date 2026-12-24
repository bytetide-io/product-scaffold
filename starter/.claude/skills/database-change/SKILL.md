---
name: database-change
description: Add or change database permissions, lifecycles, and PostgREST endpoints.
---

Read the project decisions and shared engineering rules. Inspect the current
schema and tests. Append a Sqitch change to the plan, with matching deploy,
revert, and verify files. Use the approvals example for role grants, RLS, API
views, and SQLSTATE errors. Include a pgTAP test for each caller role and an
accepted and refused transition for lifecycle changes. Give new
commands a command role as owner, never app_owner, and test that a wrong user
is refused. Run `make access` and `make contracts` and check their diffs. Run `make ci` locally
to check a freshly deployed schema and prove the revert.
