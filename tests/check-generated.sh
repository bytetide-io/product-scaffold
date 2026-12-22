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
