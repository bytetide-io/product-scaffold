BEGIN;
SELECT id, title, state FROM api.approvals WHERE false;
SELECT id, title, state, events FROM api.my_approvals WHERE false;
SELECT 1 / (has_function_privilege('app_member', 'api.review(uuid,text,uuid)', 'execute')
  AND NOT has_function_privilege('app_anon', 'api.review(uuid,text,uuid)', 'execute')
  AND NOT has_schema_privilege('app_member_command', 'api', 'create')
  AND NOT has_any_column_privilege('app_member_command', 'app.approval', 'insert, update'))::int;
SELECT 1 / (count(*) = 7)::int FROM pg_trigger WHERE tgenabled = 'O' AND tgname LIKE '\_workflow\_%'
  AND tgrelid IN ('app.approval'::regclass, 'app.approval_event'::regclass);
ROLLBACK;
