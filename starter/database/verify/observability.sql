BEGIN;
SELECT 1 / (has_schema_privilege('app_observer', 'observability', 'usage')
  AND has_function_privilege('app_observer', 'observability.queue_counters()', 'execute'))::int;
SELECT 1 / (count(*) >= 7 AND bool_and(has_table_privilege('app_observer', oid, 'select')))::int
FROM pg_class WHERE relnamespace = 'observability'::regnamespace AND relkind = 'v';
SELECT * FROM observability.delivery_health;
SELECT * FROM observability.active_machines LIMIT 1;
SELECT * FROM observability.machine_events LIMIT 1;
SELECT * FROM observability.failed_deliveries LIMIT 1;
SELECT * FROM observability.delivery_attempts LIMIT 1;
ROLLBACK;
