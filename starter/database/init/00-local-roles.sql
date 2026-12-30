-- Docker-only roles. Provision production identities independently.
CREATE ROLE app_owner NOLOGIN;
CREATE ROLE app_anon NOLOGIN;
CREATE ROLE app_reviewer NOLOGIN;
CREATE ROLE api_authenticator LOGIN NOINHERIT PASSWORD 'local-postgrest-only';
GRANT app_anon TO api_authenticator;
CREATE EXTENSION pgtap;
CREATE ROLE app_dispatcher NOLOGIN;
CREATE ROLE app_member NOLOGIN;
GRANT app_dispatcher, app_member TO api_authenticator;
-- These own API commands, so row-level security also applies inside them.
-- Never grant them to api_authenticator or any login except app_migrator below.
CREATE ROLE app_member_command NOLOGIN;
CREATE ROLE app_dispatcher_command NOLOGIN;
-- Local Unix socket only. Never grant to api_authenticator.
CREATE ROLE app_observer LOGIN;
ALTER ROLE app_observer SET default_transaction_read_only = on;
-- Sqitch deploys as this role. Managed PostgreSQL gives migrations no superuser,
-- so a missing grant or policy must fail here first. Tests still use postgres.
CREATE ROLE app_migrator LOGIN PASSWORD 'local-migrator-only';
GRANT app_owner, app_member_command, app_dispatcher_command TO app_migrator;
-- One slow query or lock must not take every API connection with it. PostgREST
-- applies the limits of the role in the token. A cancelled request gets HTTP 500
-- and changes nothing, so the caller can send it again.
ALTER ROLE app_anon SET statement_timeout = '2s';
ALTER ROLE app_anon SET lock_timeout = '500ms';
ALTER ROLE app_member SET statement_timeout = '5s';
ALTER ROLE app_member SET lock_timeout = '1s';
ALTER ROLE app_dispatcher SET statement_timeout = '5s';
ALTER ROLE app_dispatcher SET lock_timeout = '1s';
ALTER ROLE api_authenticator SET idle_in_transaction_session_timeout = '10s';
ALTER ROLE app_observer SET statement_timeout = '30s';
-- A migration that cannot get its lock gives up, so requests behind it can go on.
-- Deploy again when it is quieter.
ALTER ROLE app_migrator SET lock_timeout = '3s';
ALTER DATABASE starter OWNER TO app_migrator;
