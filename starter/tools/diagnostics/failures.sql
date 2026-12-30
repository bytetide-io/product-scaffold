WITH recent AS (
  SELECT kind, item_id AS item, job_id, created_at, attempts
  FROM observability.failed_jobs ORDER BY created_at DESC, job_id LIMIT 101
)
SELECT jsonb_build_object('truncated',count(*) > 100,
  'failures',coalesce((jsonb_agg(recent ORDER BY created_at DESC, job_id) - 100),'[]'::jsonb))
FROM recent;
