#!/bin/sh
# Run from a freshly generated starter. Edits schema files the way a developer would, in a
# copy with its own disposable stack, and expects make migration to get a database there.
set -eu
tmp=$(mktemp -d "${TMPDIR:-/tmp}/scaffold-schema-XXXXXXXXXXXX")
COMPOSE_PROJECT_NAME=$(basename "$tmp" | tr '[:upper:]' '[:lower:]')
export COMPOSE_PROJECT_NAME
trap 'docker compose --env-file .scaffold/images.env down --volumes >/dev/null 2>&1; cd /; rm -rf "$tmp"' EXIT
git clone --quiet . "$tmp/project"
cd "$tmp/project"
# Checked out on its own, so no other stack can be reached from here.
start=$(git rev-parse HEAD)
reset() { git reset --quiet --hard "$start"; git clean -fdq database; }
sqitch() { docker compose --env-file .scaffold/images.env run --rm -T sqitch "$@"; }
sql() { docker compose --env-file .scaffold/images.env exec -T db psql -XqAt -v ON_ERROR_STOP=1 -U postgres -d starter "$@"; }
edit() { # FILE OLD NEW
  node -e 'const fs=require("fs"),[f,a,b]=process.argv.slice(1),s=fs.readFileSync(f,"utf8");
    if(!s.includes(a)){console.error("Nothing to edit in "+f+": "+a);process.exit(1)} fs.writeFileSync(f,s.replaceAll(a,()=>b))' "database/schema/$1" "$2" "$3"
}
refuse() { # EXPECTED COMMAND...
  expected=$1; shift
  if report=$("$@" 2>&1) || ! echo "$report" | grep -qF "$expected"; then
    echo "$report" >&2; echo "Expected a refusal: $expected" >&2; exit 1
  fi
}
check() { node .scaffold/db/schema.mjs check; }

make schema-check

# A column with its own grant, a new type under two views, a rule, a table, an index built
# without blocking writes, and a command that another role owns. All have data beneath them.
sql -c "UPDATE app.approval SET title = 'must survive' WHERE NOT public_sample"
edit app/approval.sql 'title text NOT NULL,' 'title varchar(200) NOT NULL CHECK (title <> $$$$),
  due_on date,'
edit app/approval.sql 'workflow, version, state) ON' 'workflow, version, state, due_on) ON'
edit app/approval.sql 'USING (public_sample)' 'USING (public_sample AND created_at <= now())'
edit app/approval.sql 'COMMENT ON TABLE' 'CREATE INDEX approval_created ON app.approval(created_at);
COMMENT ON TABLE'
cat > database/schema/app/note.sql <<'SQL'
CREATE TABLE app.note (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  approval_id uuid NOT NULL REFERENCES app.approval
);
ALTER TABLE app.note ENABLE ROW LEVEL SECURITY;
ALTER TABLE app.note FORCE ROW LEVEL SECURITY;
CREATE POLICY note_owner ON app.note TO app_owner USING (true);
CREATE TRIGGER touch BEFORE INSERT ON app.note FOR EACH ROW EXECUTE FUNCTION app.touch_note();
SQL
echo 'CREATE FUNCTION app.touch_note() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RETURN NEW; END $$;' > database/schema/app/touch_note.sql
cat > database/schema/api/ping.sql <<'SQL'
SET ROLE app_member_command;
CREATE FUNCTION api.ping() RETURNS text LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$ SELECT 'pong' $$;
GRANT EXECUTE ON FUNCTION api.ping() TO app_member;
SQL
refuse 'column app.approval.due_on: grants' check
make migration NAME=everything
sqitch deploy --verify
check
sql <<'SQL'
SELECT 1 / (count(*) = 1)::int FROM app.approval WHERE title = 'must survive';
SELECT 1 / (has_column_privilege('app_member', 'app.approval', 'due_on', 'SELECT'))::int;
SELECT 1 / (pg_get_userbyid(proowner) = 'app_member_command')::int FROM pg_proc WHERE oid = 'api.ping()'::regprocedure;
SELECT 1 / (NOT has_schema_privilege('app_member_command', 'api', 'CREATE'))::int;
SQL

# Differences that sqiff does not see must not pass.
sql -c 'ALTER FUNCTION api.ping() OWNER TO app_owner'
refuse 'function api.ping(): owner' check
sql -c 'ALTER FUNCTION api.ping() OWNER TO app_member_command'
sql -c 'GRANT SELECT (created_at) ON app.approval TO app_anon'
refuse 'column app.approval.created_at: grants' check
sql -c 'REVOKE SELECT (created_at) ON app.approval FROM app_anon'
check
sqitch revert -y --to observability
reset
check

# A renamed column looks like a dropped one. Ask, and write nothing until there is an answer.
edit app/approval.sql 'title text' 'headline text'
edit app/approval.sql '(id, title,' '(id, headline,'
edit api/approvals.sql 'id, title,' 'id, headline AS title,'
edit api/my_approvals.sql 'id, title,' 'id, headline AS title,'
refuse 'This would delete data' make migration NAME=rename
test -z "$(git status --porcelain database/deploy database/revert database/verify database/sqitch.plan)"
make migration NAME=rename RENAME=app.approval.title:headline
sqitch deploy --verify
check
sql -c "SELECT 1 / (count(*) = 1)::int FROM app.approval WHERE headline = 'must survive'"
sqitch revert -y --to observability
reset

# One mistake is reported once, where it is.
edit app/feature.sql 'purpose text' 'purpose texxt'
refuse 'database/schema/app/feature.sql:3: type "texxt" does not exist' check
reset
edit app/is_assignee.sql "'sub'
\$\$;" "'sub';"
refuse 'database/schema/app/is_assignee.sql: a statement or a quote is not finished' check
reset
make migration NAME=nothing | grep -F 'Nothing to do'
test -z "$(sql -c "SELECT datname FROM pg_database WHERE datname LIKE 'scratch%'")"
echo 'Schema files and migrations stay together'
