-- One item's history, newest first.
WITH states AS (
  SELECT workflow,version,state,is_final,entered_at,exited_at,seconds
  FROM observability.state_durations WHERE item_id = :'item'::uuid
  ORDER BY exited_at DESC NULLS FIRST LIMIT 101
), events AS (
  SELECT seq,event,from_state,to_version,to_state,at
  FROM observability.item_events WHERE item_id = :'item'::uuid ORDER BY seq DESC LIMIT 101
), jobs AS (
  SELECT kind,job_id,created_at,status,attempts,due_at
  FROM observability.jobs WHERE item_id = :'item'::uuid
  ORDER BY created_at DESC,job_id LIMIT 101
), history AS (
  SELECT j.kind,j.job_id,j.created_at,j.status,j.attempts,j.due_at,
    coalesce(jsonb_agg(to_jsonb(a) - 'job_id' ORDER BY a.started_at)
      FILTER (WHERE a.job_id IS NOT NULL),'[]'::jsonb) AS history
  FROM jobs j LEFT JOIN observability.job_attempts a USING (job_id)
  GROUP BY j.kind,j.job_id,j.created_at,j.status,j.attempts,j.due_at
)
SELECT jsonb_build_object('item', :'item',
  'found', EXISTS (SELECT FROM states),
  'truncated', (SELECT count(*) > 100 FROM states) OR (SELECT count(*) > 100 FROM events)
    OR (SELECT count(*) > 100 FROM jobs),
  'states', coalesce((SELECT jsonb_agg(states ORDER BY exited_at DESC NULLS FIRST) - 100 FROM states),'[]'::jsonb),
  'events', coalesce((SELECT jsonb_agg(events ORDER BY seq DESC) - 100 FROM events),'[]'::jsonb),
  'jobs', coalesce((SELECT jsonb_agg(h ORDER BY created_at DESC,job_id) - 100 FROM history h),'[]'::jsonb));
