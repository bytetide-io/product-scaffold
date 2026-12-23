BEGIN;
SET LOCAL ROLE app_dispatcher;
SELECT api.delivery_metrics();
SELECT 1 / has_function_privilege('api.claim_delivery()', 'execute')::int;
SELECT 1 / has_function_privilege('api.finish_delivery(uuid,uuid,integer)', 'execute')::int;
SET LOCAL ROLE app_member;
SELECT 1 / has_function_privilege('api.review(uuid,text,uuid)', 'execute')::int;
ROLLBACK;
