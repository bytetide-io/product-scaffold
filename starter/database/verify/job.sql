BEGIN;
SELECT 1 / bool_and(has_function_privilege('app_worker', p.oid, 'execute')
  AND NOT has_function_privilege('app_member', p.oid, 'execute'))::int
FROM pg_proc p WHERE p.pronamespace = 'worker'::regnamespace HAVING count(*) = 5;
SELECT 1 / (NOT has_schema_privilege('app_worker_command', 'worker', 'create'))::int;
SELECT 1 / (count(*) = 1)::int FROM app.job_counters;
SELECT kind, slots, max_attempts, lease, time_limit, keep FROM app.job_kind WHERE false;
SELECT result, finished_at FROM app.job WHERE false;
ROLLBACK;
