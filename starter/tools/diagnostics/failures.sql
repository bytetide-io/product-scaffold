WITH recent AS (
  SELECT workflow, item_id AS item, delivery_id, created_at, attempts
  FROM observability.failed_deliveries ORDER BY created_at DESC, delivery_id LIMIT 101
)
SELECT jsonb_build_object('truncated',count(*) > 100,
  'failures',coalesce((jsonb_agg(recent ORDER BY created_at DESC, delivery_id) - 100),'[]'::jsonb))
FROM recent;
