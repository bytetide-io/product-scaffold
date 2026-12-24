-- Independent histories preserve concurrent states. Never infer causality by
-- pairing timestamps, which can be identical within a transaction.
WITH states AS (
  SELECT workflow,version,state_id,is_final,entered_at,exited_at,seconds
  FROM observability.state_durations
  WHERE shard_id = :'shard'::bigint AND machine_id = :'machine'::bigint
  ORDER BY entered_at DESC,state_id LIMIT 101
), events AS (
  SELECT event_id::text AS id,name,created_at,handled_at
  FROM observability.machine_events
  WHERE shard_id = :'shard'::bigint AND machine_id = :'machine'::bigint
  ORDER BY created_at DESC,event_id DESC LIMIT 101
), jobs AS (
  SELECT delivery_id,created_at,status,attempts,due_at
  FROM observability.deliveries
  WHERE shard_id = :'shard'::bigint AND machine_id = :'machine'::bigint
  ORDER BY created_at DESC,delivery_id LIMIT 101
), history AS (
  SELECT j.delivery_id,j.created_at,j.status,j.attempts,j.due_at,
    coalesce(jsonb_agg(to_jsonb(a) - 'delivery_id' ORDER BY a.started_at)
      FILTER (WHERE a.delivery_id IS NOT NULL),'[]'::jsonb) AS history
  FROM jobs j LEFT JOIN observability.delivery_attempts a USING (delivery_id)
  GROUP BY j.delivery_id,j.created_at,j.status,j.attempts,j.due_at
)
SELECT jsonb_build_object('machine', :'machine', 'shard', :'shard',
  'found', EXISTS (SELECT FROM states),
  'truncated', (SELECT count(*) > 100 FROM states) OR (SELECT count(*) > 100 FROM events)
    OR (SELECT count(*) > 100 FROM jobs),
  'states', coalesce((SELECT jsonb_agg(states ORDER BY entered_at DESC,state_id) - 100 FROM states),'[]'::jsonb),
  'events', coalesce((SELECT jsonb_agg(events ORDER BY created_at DESC,id::bigint DESC) - 100 FROM events),'[]'::jsonb),
  'deliveries', coalesce((SELECT jsonb_agg(h ORDER BY created_at DESC,delivery_id) - 100 FROM history h),'[]'::jsonb));
