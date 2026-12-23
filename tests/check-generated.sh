#!/bin/sh
# Run from a freshly generated starter. Stand in for a developer's project
# with a separate disposable stack so a regression cannot destroy local data.
set -eu
tmp=$(mktemp -d "${TMPDIR:-/tmp}/scaffold-test-XXXXXXXXXXXX")
project=$(basename "$tmp" | tr '[:upper:]' '[:lower:]')
rmdir "$tmp"
compose() { docker compose --env-file .scaffold/images.env -p "$project" "$@"; }
trap 'compose down --volumes' EXIT
sql() { compose exec -T db psql -XqAt -v ON_ERROR_STOP=1 -U postgres -d starter "$@"; }
make db-deploy COMPOSE_PROJECT_NAME="$project"
sql -c "UPDATE app.approval SET title = 'must survive' WHERE NOT public_sample"

for target in db-roundtrip ci; do
  make "$target" COMPOSE_PROJECT_NAME="$project"
  if [ "$(sql -c 'SELECT title FROM app.approval WHERE NOT public_sample')" != 'must survive' ]; then
    echo "$target changed the development database" >&2
    exit 1
  fi
done

# The included guardrails file rolls back its transaction. Deliberately break
# four rules in schemas the scaffold has never seen, then check their TAP output.
report=$(sql <<'SQL'
CREATE SCHEMA billing;
CREATE TABLE billing.invoice (amount integer);
CREATE FUNCTION billing.unsafe_read() RETURNS int LANGUAGE sql AS 'SELECT 1';
CREATE SCHEMA inventory;
GRANT USAGE ON SCHEMA inventory TO app_anon;
GRANT UPDATE (amount) ON billing.invoice TO app_reviewer;
\i /guardrails.sql
SQL
)
for failure in 'application tables' 'application functions' 'API callers cannot' 'API callers write'; do
  if ! echo "$report" | grep -q "^not ok .* - $failure"; then
    echo "$report" >&2
    echo "Missing guardrail failure for $failure" >&2
    exit 1
  fi
done

# Exercise the generator's non-legacy path against the actual vendored engine.
# Keep temporary chart files outside the project's tracked chart directory.
(
  root=$PWD
  sandbox=$(mktemp -d)
  trap 'rm -rf "$sandbox"' EXIT
  cd "$sandbox"
  mkdir -p charts database/deploy database/revert database/verify
  cp "$root/charts/approval-1.0.0.scxml" charts/approval-2.0.0.scxml
  echo 'chart_approval_2_0_0 [delivery]' > database/sqitch.plan
  node "$root/tools/charts.cjs" generate
  node "$root/tools/charts.cjs" check
  cd "$root"
  sql < "$sandbox/database/deploy/chart_approval_2_0_0.sql"
  sql < "$sandbox/database/verify/chart_approval_2_0_0.sql"
  sql <<'SQL'
BEGIN;
SET LOCAL ROLE app_owner;
INSERT INTO app.approval(title,machine_id)
SELECT 'Generated approval',id FROM fsm.start_machine_with_latest_statechart('approval');
SELECT 1 / (api.approval_event(id,'approve',gen_random_uuid()) = 'approved')::int
FROM app.approval WHERE title = 'Generated approval';
SELECT 1 / (count(*) = 1)::int FROM app.delivery;
ROLLBACK;
SQL
  revert="$sandbox/database/revert/chart_approval_2_0_0.sql"
  sql <<'SQL'
SELECT id FROM fsm.start_machine_with_latest_statechart('approval');
SQL
  if report=$(sql < "$revert" 2>&1) || ! echo "$report" | grep -q 'cannot revert chart with live machines'; then
    echo "Expected rollback to refuse a live machine. $report" >&2
    exit 1
  fi
  sql <<'SQL'
WITH removed AS (
  DELETE FROM fsm.state_machine
  WHERE statechart_id = (SELECT id FROM fsm.statechart WHERE name = 'approval' AND version = fsm.to_semver('2.0.0'))
  RETURNING id
)
SELECT 1 / (count(*) = 1)::int FROM removed;
SQL
  sql < "$revert"
)
