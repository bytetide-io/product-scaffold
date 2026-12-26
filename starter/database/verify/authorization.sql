BEGIN;
SELECT 1 / (to_regprocedure('api.approval_event(uuid,text,uuid)') IS NULL)::int;
SELECT 1 / (count(*) = 4)::int FROM pg_proc p JOIN pg_roles r ON r.oid = p.proowner
WHERE p.pronamespace = 'api'::regnamespace AND r.rolname IN ('app_member_command', 'app_dispatcher_command');
SELECT 1 / (NOT has_schema_privilege('app_member_command', 'api', 'create')
  AND NOT has_schema_privilege('app_dispatcher_command', 'api', 'create'))::int;
SELECT id, title, state, events FROM api.my_approvals WHERE false;
SELECT 1 / has_table_privilege('app_member', 'api.my_approvals', 'select')::int;
SELECT 1 / has_function_privilege('app_dispatcher', 'api.delivery_metrics()', 'execute')::int;
ROLLBACK;
