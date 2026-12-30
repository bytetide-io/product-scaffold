-- Every role the product uses, for Docker and Cloud SQL alike. Safe to run again.
-- It needs CREATEROLE and CREATEDB, not superuser. Passwords come from the environment.
\set ON_ERROR_STOP on
\getenv authenticator_password AUTHENTICATOR_PASSWORD
\getenv migrator_password MIGRATOR_PASSWORD

SELECT format('CREATE ROLE %I NOLOGIN', name)
FROM unnest(ARRAY[
  'app_owner', 'app_anon', 'app_member', 'app_dispatcher', 'app_reviewer',
  -- These own API commands, so row-level security also applies inside them.
  -- Never grant them to api_authenticator or any login except app_migrator.
  'app_member_command', 'app_dispatcher_command',
  -- Reads diagnostics. Never grant it to api_authenticator.
  'app_observer',
  'api_authenticator', 'app_migrator'
]) name
WHERE to_regrole(name) IS NULL \gexec

-- PostgREST signs in as api_authenticator and becomes the role named in the token.
ALTER ROLE api_authenticator LOGIN NOINHERIT PASSWORD :'authenticator_password';
GRANT app_anon, app_member, app_dispatcher TO api_authenticator;

ALTER ROLE app_observer SET default_transaction_read_only = on;

-- Sqitch deploys as this role. Managed PostgreSQL gives migrations no superuser,
-- so a missing grant or policy must fail locally first. Local tests use postgres.
ALTER ROLE app_migrator LOGIN PASSWORD :'migrator_password';
GRANT app_owner, app_member_command, app_dispatcher_command TO app_migrator;
-- Handing the database over takes membership in its new owner, for a moment.
GRANT app_migrator TO CURRENT_USER;
ALTER DATABASE :"DBNAME" OWNER TO app_migrator;
-- Cloud SQL lets only its administrator create extensions.
CREATE EXTENSION IF NOT EXISTS ltree WITH SCHEMA public;
REVOKE app_migrator FROM CURRENT_USER;
