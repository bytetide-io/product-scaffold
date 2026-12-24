WITH summary AS (
  SELECT version, state_id, is_final,
         count(*) FILTER (WHERE exited_at IS NULL) AS current_count,
         count(exited_at) AS completed_visits,
         round(avg(seconds) FILTER (WHERE exited_at IS NOT NULL),3) AS mean_completed_seconds,
         max(seconds) FILTER (WHERE exited_at IS NULL AND NOT is_final) AS oldest_active_seconds
  FROM observability.state_durations WHERE workflow = :'workflow'
  GROUP BY version,state_id,is_final
)
SELECT jsonb_build_object('workflow', :'workflow',
  'states',coalesce(jsonb_agg(summary ORDER BY version,state_id),'[]'::jsonb)) FROM summary;
