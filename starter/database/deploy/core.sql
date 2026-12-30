BEGIN;
SET LOCAL search_path = public;
REVOKE CREATE ON SCHEMA public FROM PUBLIC;
-- init/00-roles.sql installs ltree, because a migration may not on Cloud SQL.
\ir ../vendor/pg_statecharts/pg_statecharts.plain.sql
REVOKE ALL ON SCHEMA fsm FROM PUBLIC;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA fsm FROM PUBLIC;
DROP FUNCTION public.to_semver(text);
ALTER FUNCTION fsm.notify_state_machine(bigint, text, jsonb, bigint, bigint, bigint, text)
  SET search_path = pg_catalog, public, pg_temp;
-- The migration owner uses the engine. API callers receive only API privileges.
GRANT USAGE ON SCHEMA fsm TO app_owner;
GRANT ALL ON ALL TABLES IN SCHEMA fsm TO app_owner;
GRANT USAGE ON ALL SEQUENCES IN SCHEMA fsm TO app_owner;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA fsm TO app_owner;
CREATE SCHEMA app AUTHORIZATION app_owner;
CREATE SCHEMA api AUTHORIZATION app_owner;
ALTER DEFAULT PRIVILEGES FOR ROLE app_owner REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;
GRANT USAGE ON SCHEMA api TO app_anon, app_reviewer;
COMMIT;
