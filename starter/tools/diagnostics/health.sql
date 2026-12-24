SELECT jsonb_build_object(
  'as_of', statement_timestamp(),
  'active_machines', (SELECT count(*) FROM observability.active_machines),
  'delivery', counters || jsonb_build_object('ready',ready)
) FROM observability.delivery_health;
