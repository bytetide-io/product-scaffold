BEGIN;
REVOKE CREATE ON SCHEMA public FROM PUBLIC;
CREATE SCHEMA app AUTHORIZATION app_owner;
CREATE SCHEMA api AUTHORIZATION app_owner;
CREATE SCHEMA worker AUTHORIZATION app_owner;
ALTER DEFAULT PRIVILEGES FOR ROLE app_owner REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;
ALTER DEFAULT PRIVILEGES FOR ROLE app_member_command REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;
ALTER DEFAULT PRIVILEGES FOR ROLE app_worker_command REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;
GRANT USAGE ON SCHEMA api TO app_anon, app_member;
GRANT USAGE ON SCHEMA worker TO app_worker;
-- API and worker commands run as these roles. They own no tables, so row-level security
-- limits what a command without a check can do.
GRANT USAGE ON SCHEMA app TO app_member_command, app_worker_command;
COMMIT;
