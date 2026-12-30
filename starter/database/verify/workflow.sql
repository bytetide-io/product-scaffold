BEGIN;
SELECT workflow.available_events('none', '1.0.0', 'none');
SELECT 1 / (has_function_privilege('app_member', 'workflow.available_events(text,text,text)', 'execute')
  AND NOT has_function_privilege('app_member_command', 'workflow.attach(text,regclass,regclass)', 'execute'))::int;
SELECT 1 / (count(*) = 5)::int FROM pg_proc
WHERE pronamespace = 'workflow'::regnamespace AND prorettype = 'trigger'::regtype;
ROLLBACK;
