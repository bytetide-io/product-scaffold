BEGIN;
SELECT 1 / (to_regprocedure('api.approval_event(uuid,text,uuid)') IS NULL)::int;
SELECT 1 / (count(*) = 4)::int FROM pg_proc p JOIN pg_roles r ON r.oid = p.proowner
WHERE p.pronamespace = 'api'::regnamespace AND r.rolname IN ('app_member_command', 'app_dispatcher_command');
SET LOCAL ROLE app_member;
SELECT id, title, state, events FROM api.my_approvals WHERE false;
SET LOCAL ROLE app_dispatcher;
SELECT api.delivery_metrics();
ROLLBACK;
