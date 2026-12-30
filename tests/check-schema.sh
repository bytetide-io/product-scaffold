#!/bin/sh
# Run from a freshly generated starter. Edits schema files the way a developer would, in a
# copy with its own disposable stack, and expects make migration to get a database there.
set -eu
tmp=$(mktemp -d "${TMPDIR:-/tmp}/scaffold-schema-XXXXXXXXXXXX")
COMPOSE_PROJECT_NAME=$(basename "$tmp" | tr '[:upper:]' '[:lower:]')
# Leave the port of a running development database alone.
DB_PORT=
export COMPOSE_PROJECT_NAME DB_PORT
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

# While an index builds between two parts of a deployment, every command must already have
# its own role and every table its own grants. Otherwise a wrong tenant could get in.
edit app/approval.sql 'title text NOT NULL,' 'title text NOT NULL UNIQUE,'
edit api/review.sql 'p_request_key uuid)' "p_request_key uuid, p_note text DEFAULT NULL)"
edit api/review.sql 'uuid, text, uuid)' 'uuid, text, uuid, text)'
make migration NAME=window
sqitch deploy --verify --to window
sql <<'SQL'
SELECT 1 / (pg_get_userbyid(proowner) = 'app_member_command')::int FROM pg_proc WHERE proname = 'review' AND pronamespace = 'api'::regnamespace;
SQL
sqitch deploy --verify
check
sqitch revert -y --to observability
reset

# Shortening text must stop on a value that is too long, never cut it.
sql -c "UPDATE app.approval SET title = 'a very long title that matters' WHERE public_sample"
edit app/approval.sql 'title text' 'title varchar(25)'
make migration NAME=shorten
refuse 'value too long' sqitch deploy --verify
sql -c "SELECT 1 / (count(*) = 1)::int FROM app.approval WHERE title = 'a very long title that matters'"
reset
# A conversion that rounds needs a yes.
edit app/approval.sql 'created_at timestamptz NOT NULL DEFAULT clock_timestamp()' 'created_at date NOT NULL DEFAULT current_date'
refuse 'can round or cut existing values' make migration NAME=dates
reset

edit app/approval.sql 'title text NOT NULL' 'title integer NOT NULL'
refuse 'can round or cut existing values' make migration NAME=zeros
reset

# A wider unique key stays in force until the narrower one is ready, also when that fails.
# A required column and IN (...) on a varchar, which PostgreSQL prints in two ways, are ordinary.
edit app/assignment.sql 'tenant_id uuid NOT NULL,' 'tenant_id uuid NOT NULL,
  code text,
  zip text,
  kind varchar(10) DEFAULT $$new$$ CHECK (kind IN ($$new$$, $$old$$)),
  CONSTRAINT one UNIQUE (code, zip),'
edit app/assignment.sql 'COMMENT ON TABLE' 'CREATE INDEX assignment_kind ON app.assignment(kind) WHERE kind IN ($$new$$, $$old$$);
COMMENT ON TABLE'
echo 'CREATE VIEW app.kinds AS SELECT kind FROM app.assignment WHERE kind IN ($$new$$, $$old$$);' > database/schema/app/kinds.sql
make migration NAME=wide
sqitch deploy --verify
check
sql <<'SQL'
INSERT INTO app.approval(title) VALUES ('u1'), ('u2');
INSERT INTO app.assignment(approval_id, tenant_id, reviewer, code, zip)
SELECT id, gen_random_uuid(), 'alex', 'q', title FROM app.approval WHERE title IN ('u1', 'u2');
SQL
git add -A; git commit --quiet -m wide
edit app/assignment.sql 'UNIQUE (code, zip)' 'UNIQUE (code)'
edit app/assignment.sql '  code text,' '  code text NOT NULL,'
make migration NAME=narrow
if grep -lE 'IN \(|kind' database/deploy/narrow*.sql; then echo 'An unchanged rule was rewritten' >&2; exit 1; fi
refuse 'could not create unique index' sqitch deploy --verify
sql -c "SELECT 1 / (pg_get_constraintdef(oid) = 'UNIQUE (code, zip)')::int FROM pg_constraint WHERE conname = 'one'"
sql -c "UPDATE app.assignment SET code = zip"
sqitch deploy --verify
check
sql -c "DELETE FROM app.assignment; DELETE FROM app.approval WHERE title IN ('u1', 'u2')"
sqitch revert -y --to observability
reset

# Data goes last. If the index cannot be built, the old column is still there, and
# deploying again works once the duplicates are gone.
edit app/assignment.sql 'tenant_id uuid NOT NULL,' 'tenant_id uuid NOT NULL,
  note text,'
make migration NAME=note
sqitch deploy --verify
sql <<'SQL'
INSERT INTO app.approval(title) VALUES ('twice'), ('twice');
INSERT INTO app.assignment SELECT id, gen_random_uuid(), 'alex', 'keep me' FROM app.approval WHERE title = 'twice' LIMIT 1;
SQL
git add -A; git commit --quiet -m note
edit app/assignment.sql '
  note text,' ''
edit app/approval.sql 'title text NOT NULL,' 'title text NOT NULL UNIQUE,'
make migration NAME=swap DROP=yes
refuse 'could not create unique index' sqitch deploy --verify
sql -c "SELECT 1 / (count(*) = 1)::int FROM app.assignment WHERE note = 'keep me'"
sql -c "UPDATE app.approval SET title = 'once' WHERE id IN (SELECT approval_id FROM app.assignment)"
sqitch deploy --verify
check
sql -c "DELETE FROM app.assignment; DELETE FROM app.approval WHERE title IN ('once', 'twice')"
sqitch revert -y --to observability
reset

# A step that needs a person is written into the new change, never into a merged one.
edit app/feature.sql 'purpose text NOT NULL' 'owner_team text NOT NULL,
  purpose text NOT NULL'
refuse 'Finish database/deploy/team.sql by hand' make migration NAME=team
grep -q 'FINISH BY HAND: table column app.feature.owner_team' database/deploy/team.sql
git diff --quiet HEAD -- database/deploy database/revert database/verify
reset

# Composite types, quoted names and comments that look like headings or end a quote.
echo 'CREATE TYPE app.money AS (amount int, currency text);' > database/schema/app/money.sql
cat > database/schema/app/odd.sql <<'SQL'
CREATE TABLE app."Odd Name" ("a.b" int, "it's" text);
ALTER TABLE app."Odd Name" ENABLE ROW LEVEL SECURITY;
ALTER TABLE app."Odd Name" FORCE ROW LEVEL SECURITY;
CREATE POLICY odd_owner ON app."Odd Name" TO app_owner USING (true);
GRANT SELECT ("a.b") ON app."Odd Name" TO app_member;
COMMENT ON TABLE app."Odd Name" IS 'It''s $$ odd.

-- table app.approval';
SQL
make migration NAME=odd
sqitch deploy --verify
check
sqitch revert -y --to observability
reset

# Less access is a change too.
edit app/approval_event.sql 'GRANT SELECT, INSERT (item_id' 'GRANT SELECT (item_id, request_key, to_state), INSERT (item_id'
make migration NAME=tighten
grep -q 'REVOKE SELECT ON app.approval_event FROM app_member_command' database/deploy/tighten.sql
reset

# Settings that sqiff ignores are still differences, and order never decides the result.
echo 'CREATE RULE keep AS ON DELETE TO app.feature DO INSTEAD NOTHING;' >> database/schema/app/feature.sql
refuse 'rule app.feature keep' check
reset
sql -c 'ALTER TABLE app.job_attempt SET UNLOGGED'
refuse 'relation app.job_attempt: storage' check
sql -c 'ALTER TABLE app.job_attempt SET LOGGED'
echo 'GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA app TO app_observer;' > database/schema/app/all.sql
refuse 'ON ALL does not belong in a schema file' check
reset

# A renamed column looks like a dropped one. Ask, and write nothing until there is an answer.
edit app/approval.sql 'title text' 'headline text'
edit app/approval.sql '(id, title,' '(id, headline,'
edit api/approvals.sql 'id, title,' 'id, headline AS title,'
edit api/my_approvals.sql 'id, title,' 'id, headline AS title,'
refuse 'This would delete or change existing data' make migration NAME=rename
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
