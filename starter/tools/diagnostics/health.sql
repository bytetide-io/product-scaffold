SELECT jsonb_build_object(
  'as_of', statement_timestamp(),
  'active_items', (SELECT count(*) FROM observability.active_items),
  'jobs', to_jsonb(health)
) FROM observability.job_health health;
