BEGIN;
SELECT 1 / enabled::int FROM app.feature WHERE name = 'deliveries';
SELECT 1 / (has_table_privilege('app_dispatcher_command', 'app.feature', 'select')
  AND NOT has_table_privilege('app_dispatcher_command', 'app.feature', 'update'))::int;
SELECT 1 / (api.delivery_metrics() ? 'recently_failed')::int;
ROLLBACK;
