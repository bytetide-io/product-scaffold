BEGIN;
DROP SCHEMA api;
DROP SCHEMA app;
DROP SCHEMA fsm CASCADE;
DROP TYPE public.fsm_event_payload;
DROP TYPE public.fsm_callback_name;
DROP EXTENSION ltree;
ALTER DEFAULT PRIVILEGES FOR ROLE app_owner GRANT EXECUTE ON FUNCTIONS TO PUBLIC;
GRANT CREATE ON SCHEMA public TO pg_database_owner;
-- The starter never grants CREATE on public to application roles.
COMMIT;
