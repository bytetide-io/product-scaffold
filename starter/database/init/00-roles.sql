-- Every role the product uses, for Docker and Cloud SQL alike. Safe to run again.
-- It needs CREATEROLE and CREATEDB, not superuser. Passwords come from the environment.
\set ON_ERROR_STOP on
\getenv authenticator_password AUTHENTICATOR_PASSWORD
\getenv migrator_password MIGRATOR_PASSWORD
\getenv worker_password WORKER_PASSWORD

SELECT format('CREATE ROLE %I NOLOGIN', name)
FROM unnest(ARRAY[
  'app_owner', 'app_anon', 'app_member',
  -- These own API and worker commands, so row-level security also applies inside them.
  -- Never grant them to api_authenticator or any login except app_migrator.
  'app_member_command', 'app_worker_command',
  -- Reads diagnostics. Never grant it to api_authenticator.
  'app_observer',
  'api_authenticator', 'app_migrator', 'app_worker'
]) name
WHERE to_regrole(name) IS NULL \gexec

-- PostgREST signs in as api_authenticator and becomes the role named in the token.
ALTER ROLE api_authenticator LOGIN NOINHERIT PASSWORD :'authenticator_password';
GRANT app_anon, app_member TO api_authenticator;

ALTER ROLE app_observer SET default_transaction_read_only = on;

-- Sqitch deploys as this role. Managed PostgreSQL gives migrations no superuser,
-- so a missing grant or policy must fail locally first. Local tests use postgres.
ALTER ROLE app_migrator LOGIN PASSWORD :'migrator_password';
GRANT app_owner, app_member_command, app_worker_command TO app_migrator;

-- The worker signs in directly and can only call the commands in the worker schema.
-- Never grant this role to api_authenticator, or those commands become reachable over HTTP.
ALTER ROLE app_worker LOGIN PASSWORD :'worker_password';

-- One slow query or lock must not take every API connection with it. PostgREST
-- applies the limits of the role in the token. A cancelled request gets HTTP 500
-- and changes nothing, so the caller can send it again.
ALTER ROLE app_anon SET statement_timeout = '2s';
ALTER ROLE app_anon SET lock_timeout = '500ms';
ALTER ROLE app_member SET statement_timeout = '5s';
ALTER ROLE app_member SET lock_timeout = '1s';
ALTER ROLE app_worker SET statement_timeout = '5s';
ALTER ROLE app_worker SET lock_timeout = '1s';
ALTER ROLE api_authenticator SET idle_in_transaction_session_timeout = '10s';
ALTER ROLE app_observer SET statement_timeout = '30s';
-- A migration that cannot get its lock gives up, so requests behind it can go on.
-- Deploy again when it is quieter.
ALTER ROLE app_migrator SET lock_timeout = '3s';

-- Handing the database over takes membership in its new owner, for a moment.
GRANT app_migrator TO CURRENT_USER;
ALTER DATABASE :"DBNAME" OWNER TO app_migrator;
REVOKE app_migrator FROM CURRENT_USER;
