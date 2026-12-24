WITH recent AS (
  SELECT shard_id::text AS shard, machine_id::text AS machine, delivery_id, created_at, attempts
  FROM observability.failed_deliveries ORDER BY created_at DESC, delivery_id LIMIT 101
)
SELECT jsonb_build_object('truncated',count(*) > 100,
  'failures',coalesce((jsonb_agg(recent ORDER BY created_at DESC, delivery_id) - 100),'[]'::jsonb))
FROM recent;
