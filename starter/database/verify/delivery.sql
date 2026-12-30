BEGIN;
SELECT 1 / bool_and(has_function_privilege('app_dispatcher', f, 'execute')
  AND NOT has_function_privilege('app_member', f, 'execute'))::int
FROM unnest(ARRAY['api.claim_delivery()','api.finish_delivery(uuid,uuid,integer)','api.delivery_metrics()']) f;
SELECT 1 / (NOT has_schema_privilege('app_dispatcher_command', 'api', 'create'))::int;
SELECT 1 / (count(*) = 1)::int FROM app.delivery_counters;
ROLLBACK;
