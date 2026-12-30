BEGIN;
SELECT 1 / bool_and(obj_description(name::regclass, 'pg_class') IS NOT NULL)::int
FROM unnest(ARRAY[
  'app.approval',
  'app.approval_receipt',
  'app.assignment',
  'app.delivery',
  'app.delivery_attempt',
  'api.approvals',
  'api.my_approvals',
  'observability.state_durations',
  'observability.active_machines',
  'observability.machine_events',
  'observability.deliveries',
  'observability.delivery_attempts',
  'observability.failed_deliveries',
  'observability.delivery_health'
]) name;
SELECT 1 / bool_and(obj_description(name::regprocedure, 'pg_proc') IS NOT NULL)::int
FROM unnest(ARRAY[
  'api.review(uuid, text, uuid)',
  'api.claim_delivery()',
  'api.finish_delivery(uuid, uuid, integer)',
  'api.delivery_metrics()'
]) name;
ROLLBACK;
