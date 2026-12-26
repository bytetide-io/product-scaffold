BEGIN;
-- Migrations cannot become API roles, so ask for each role's privileges by name.
SELECT 1 / (has_schema_privilege('app_dispatcher', 'api', 'usage')
  AND has_schema_privilege('app_member', 'api', 'usage'))::int;
SELECT 1 / has_function_privilege('app_dispatcher', 'api.delivery_metrics()', 'execute')::int;
SELECT 1 / has_function_privilege('app_dispatcher', 'api.claim_delivery()', 'execute')::int;
SELECT 1 / has_function_privilege('app_dispatcher', 'api.finish_delivery(uuid,uuid,integer)', 'execute')::int;
SELECT 1 / has_function_privilege('app_member', 'api.review(uuid,text,uuid)', 'execute')::int;
ROLLBACK;
