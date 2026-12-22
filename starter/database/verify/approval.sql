BEGIN;
SELECT id, title, state FROM api.approvals WHERE false;
SELECT 1 / has_function_privilege('app_reviewer', 'api.approval_event(uuid,text,uuid)', 'execute')::int;
ROLLBACK;
