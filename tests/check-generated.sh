#!/bin/sh
# Run from a freshly generated starter. Stand in for a developer's project
# with a separate disposable stack so a regression cannot destroy local data.
set -eu
# Break each frontend rule once and expect the shared checks to refuse it.
node "$(dirname "$0")/web-rules.mjs"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/scaffold-test-XXXXXXXXXXXX")
project=$(basename "$tmp" | tr '[:upper:]' '[:lower:]')
rmdir "$tmp"
compose() { docker compose --env-file .scaffold/images.env -p "$project" "$@"; }
trap 'compose down --volumes' EXIT
# Migrations run as the deploying role, which is not a superuser.
migrate() { compose exec -T db psql -XqAt -v ON_ERROR_STOP=1 -U app_migrator -d starter "$@"; }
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

# The explorer must show this database and none of its rows.
COMPOSE_PROJECT_NAME="$project" node "$(dirname "$0")/explore.mjs"

# The included guardrails file rolls back its transaction. Deliberately break
# five rules in schemas the scaffold has never seen, then check their TAP output.
report=$(sql <<'SQL'
CREATE SCHEMA billing;
CREATE TABLE billing.invoice (amount integer);
CREATE FUNCTION billing.unsafe_read() RETURNS int LANGUAGE sql AS 'SELECT 1';
CREATE SCHEMA inventory;
GRANT USAGE ON SCHEMA inventory TO app_anon;
GRANT UPDATE (amount) ON billing.invoice TO app_reviewer;
CREATE FUNCTION api.unrestricted() RETURNS SETOF text LANGUAGE sql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp AS 'SELECT title FROM app.approval';
ALTER FUNCTION api.unrestricted() OWNER TO app_owner;
\i /guardrails.sql
SQL
)
for failure in 'application tables' 'application functions' 'API callers cannot' 'API callers write' 'privileged functions'; do
  if ! echo "$report" | grep -q "^not ok .* - $failure"; then
    echo "$report" >&2
    echo "Missing guardrail failure for $failure" >&2
    exit 1
  fi
done

# Exempting the migration role must not let an API caller become it.
for role in api_authenticator app_member; do
  report=$(sql <<SQL
GRANT app_migrator TO $role;
\\i /guardrails.sql
REVOKE app_migrator FROM $role;
SQL
)
  if ! echo "$report" | grep -q "^# .*($role)"; then
    echo "$report" >&2
    echo "Expected the guardrails to refuse $role as a migrator" >&2
    exit 1
  fi
done

# Nor may PostgREST's login become a database owner that has nothing to do with
# the API owner, whatever the product calls that login.
for login in api_authenticator authenticator; do
  report=$(sql <<SQL
CREATE ROLE rogue NOLOGIN BYPASSRLS;
SELECT 'CREATE ROLE authenticator LOGIN NOINHERIT' WHERE '$login' = 'authenticator' \\gexec
GRANT rogue TO $login;
ALTER DATABASE starter OWNER TO rogue;
\\i /guardrails.sql
ALTER DATABASE starter OWNER TO app_migrator;
DROP ROLE rogue;
DROP ROLE IF EXISTS authenticator;
SQL
)
  if ! echo "$report" | grep -qF "($login)"; then
    echo "$report" >&2
    echo "Expected the guardrails to refuse $login as a database owner" >&2
    exit 1
  fi
done

# A migration that forgets SET ROLE must not leave a privileged function with
# the migration role, even outside the API schema.
migrate <<'SQL'
CREATE SCHEMA forgotten;
CREATE FUNCTION forgotten.read() RETURNS int LANGUAGE sql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp AS 'SELECT 1';
REVOKE EXECUTE ON FUNCTION forgotten.read() FROM PUBLIC;
SQL
report=$(sql -c '\i /guardrails.sql')
migrate -c 'DROP SCHEMA forgotten CASCADE'
if ! echo "$report" | grep -qF '("forgotten.read()",app_migrator)'; then
  echo "$report" >&2
  echo 'Expected the guardrails to refuse a privileged function of the migration role' >&2
  exit 1
fi

# A command stays limited by row-level security only if nothing it calls or reads
# hands it the table owner's rights. A role without time limits can block the rest.
report=$(sql <<'SQL'
BEGIN;
SET LOCAL ROLE app_owner;
CREATE FUNCTION app.careless_rename(p_id uuid, p_title text) RETURNS void LANGUAGE sql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp AS 'UPDATE app.approval SET title = p_title WHERE id = p_id';
GRANT EXECUTE ON FUNCTION app.careless_rename(uuid, text) TO app_member_command;
CREATE VIEW app.careless_view AS SELECT title FROM app.approval;
GRANT SELECT ON app.careless_view TO app_member_command;
CREATE VIEW app.careless_delete AS SELECT id FROM app.approval;
GRANT DELETE ON app.careless_delete TO app_member_command;
CREATE FUNCTION app.careless_trigger() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp AS 'BEGIN UPDATE app.approval SET title = NEW.title WHERE id = NEW.id; RETURN NEW; END';
CREATE TABLE app.careless_write (id uuid, title text);
CREATE TRIGGER careless BEFORE INSERT ON app.careless_write FOR EACH ROW EXECUTE FUNCTION app.careless_trigger();
GRANT INSERT (id, title) ON app.careless_write TO app_member_command;
RESET ROLE;
ALTER ROLE app_member RESET lock_timeout;
ALTER ROLE app_anon SET statement_timeout = 0;
ALTER ROLE app_migrator RESET lock_timeout;
COMMIT;
\i /guardrails.sql
DROP VIEW app.careless_view, app.careless_delete;
DROP TABLE app.careless_write;
DROP FUNCTION app.careless_trigger();
DROP FUNCTION app.careless_rename(uuid, text);
ALTER ROLE app_member SET lock_timeout = '1s';
ALTER ROLE app_anon SET statement_timeout = '2s';
ALTER ROLE app_migrator SET lock_timeout = '3s';
SQL
)
for found in '"app.careless_rename(uuid,text)",app_owner' 'app.careless_view,app_owner' 'app.careless_delete,app_owner' '"app.careless_trigger()",app_owner' \
  'app_member,lock_timeout' 'app_anon,statement_timeout' 'app_migrator,lock_timeout'; do
  if ! echo "$report" | grep -qF "($found)"; then
    echo "$report" >&2
    echo "Expected the guardrails to report $found" >&2
    exit 1
  fi
done

# The same changes must show up as a reviewable permission difference.
if report=$(make access-check COMPOSE_PROJECT_NAME="$project" 2>&1) ||
  ! echo "$report" | grep -q '^+function api.unrestricted(): runs as app_owner'; then
  echo "Expected the access record to report the new function. $report" >&2
  exit 1
fi
sql -c 'DROP FUNCTION api.unrestricted()'

# A command nobody proved to turn a caller away is named.
migrate -c "SET ROLE app_owner; CREATE FUNCTION api.untested() RETURNS int LANGUAGE sql AS 'SELECT 1'; GRANT EXECUTE ON FUNCTION api.untested() TO app_member; CREATE VIEW api.untested_view AS SELECT 1 AS one; GRANT SELECT (one) ON api.untested_view TO app_member"
if report=$(make refusal-tests COMPOSE_PROJECT_NAME="$project" 2>&1) || ! echo "$report" | grep -q 'No refusal test for: api.untested api.untested_view$'; then
  echo "Expected a missing refusal test to be reported. $report" >&2
  exit 1
fi
migrate -c 'DROP FUNCTION api.untested(); DROP VIEW api.untested_view'

# Weakened shared checks must fail before any of them run.
cp .scaffold/db/guardrails.sql "${TMPDIR:-/tmp}/$project.sql"
echo 'SELECT 1;' > .scaffold/db/guardrails.sql
if report=$(make scaffold-check 2>&1) || ! echo "$report" | grep -q 'differ from scaffold.lock'; then
  echo "Expected the lock check to reject edited guardrails. $report" >&2
  exit 1
fi
cat "${TMPDIR:-/tmp}/$project.sql" > .scaffold/db/guardrails.sql
rm "${TMPDIR:-/tmp}/$project.sql"
make scaffold-check

# A new product starts unplanned, and an unfinished plan is not approved.
if report=$(make plan-check 2>&1) || ! echo "$report" | grep -q 'new-project skill'; then
  echo "Expected a new project to ask for a plan. $report" >&2
  exit 1
fi
if report=$(node tools/plan.cjs .claude/skills/new-project/plan-template.md 2>&1) ||
  ! echo "$report" | grep -q 'TODO left in: Rules'; then
  echo "Expected the plan check to refuse the empty template. $report" >&2
  exit 1
fi

# The project's own hook must refuse an unclear merge and leave other commands alone.
hook=$(node -p "require('./.claude/settings.json').hooks.PreToolUse.find(h => h.matcher === 'Bash').hooks[0].command")
merge_hook() { printf '{"tool_input":{"command":"%s"}}' "$1" | CLAUDE_PROJECT_DIR=$PWD sh -c "$hook"; }
merge_hook 'git status'
merge_hook 'git merge origin/main'
status=0
report=$(merge_hook 'gh pr merge 1' 2>&1) || status=$?
if [ "$status" != 2 ] || ! echo "$report" | grep -q 'merge blocked'; then
  echo "Expected the hook to block an unclear merge. $report" >&2
  exit 1
fi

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
  migrate < "$sandbox/database/deploy/chart_approval_2_0_0.sql"
  migrate < "$sandbox/database/verify/chart_approval_2_0_0.sql"
  sql <<'SQL'
BEGIN;
SET LOCAL ROLE app_owner;
INSERT INTO app.approval(title,machine_id)
SELECT 'Generated approval',id FROM fsm.start_machine_with_latest_statechart('approval');
INSERT INTO app.assignment
SELECT id,'00000000-0000-0000-0000-000000000001','alex' FROM app.approval WHERE title = 'Generated approval';
SET LOCAL request.jwt.claims = '{"sub":"alex","tenant":"00000000-0000-0000-0000-000000000001"}';
SELECT 1 / (app.transition_approval(id,'approve',gen_random_uuid()) = 'approved')::int
FROM app.approval WHERE title = 'Generated approval';
SELECT 1 / (count(*) = 1)::int FROM app.delivery;
ROLLBACK;
SQL
  revert="$sandbox/database/revert/chart_approval_2_0_0.sql"
  sql <<'SQL'
SELECT id FROM fsm.start_machine_with_latest_statechart('approval');
SQL
  if report=$(migrate < "$revert" 2>&1) || ! echo "$report" | grep -q 'cannot revert chart with live machines'; then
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
  migrate < "$revert"
)

# Check the actual CLI with a failed job in this disposable project.
machine=$(sql -c 'SELECT machine_id FROM app.approval WHERE public_sample')
sql <<'SQL'
INSERT INTO app.assignment
SELECT id,'00000000-0000-0000-0000-000000000001','alex' FROM app.approval WHERE public_sample;
SET request.jwt.claims = '{"sub":"alex","tenant":"00000000-0000-0000-0000-000000000001"}';
SELECT api.review(id,'approve',gen_random_uuid()) FROM app.approval WHERE public_sample;
WITH job AS (SELECT api.claim_delivery() AS value)
SELECT api.finish_delivery((value->>'id')::uuid,(value->>'lease')::uuid,400) FROM job;
SQL
(
  export COMPOSE_PROJECT_NAME="$project"
  bin=$(mktemp -d)
  trap 'rm -rf "$bin"' EXIT
  go -C .scaffold/cli build -o "$bin/test-scaffold" .
  TEST_CLI="$bin/test-scaffold" TEST_MACHINE="$machine" node <<'JS'
const {execFileSync} = require('node:child_process')
const assert = require('node:assert/strict')
function read(...args) {
  const raw = execFileSync(process.env.TEST_CLI,[...args,'--json'],{encoding:'utf8'})
  assert.doesNotMatch(raw,/"(token|lease|request_key|data|reviewer|approval_id)":/)
  return JSON.parse(raw)
}
const health = read('health')
assert.equal(health.delivery.failed,1)
assert.equal(health.active_machines,1)
const failed = read('failures').failures
assert.equal(failed.length,1)
const job = failed[0]
assert.equal(job.machine,process.env.TEST_MACHINE)
const trace = read('trace','--machine',job.machine,'--shard',job.shard)
assert.equal(trace.deliveries[0].delivery_id,job.delivery_id)
assert.equal(trace.deliveries[0].history[0].http_status,400)
assert.ok(trace.events.some(event=>event.name==='approve'))
assert.ok(trace.states.some(state=>state.state_id==='approved'))
assert.equal(read('trace','--machine',job.machine,'--shard','999').found,false)
assert.ok(read('inspect','approval').states.some(state=>state.state_id==='pending'))
console.log('Read-only workflow diagnostics passed')
JS
)
