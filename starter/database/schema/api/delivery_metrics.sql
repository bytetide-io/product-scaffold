SET ROLE app_dispatcher_command;
-- Only totals leave the private schema.
CREATE FUNCTION api.delivery_metrics() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
  SELECT to_jsonb(c) FROM app.delivery_counters c
$$;
COMMENT ON FUNCTION api.delivery_metrics() IS
  'Counts of notifications by status, with the age of the oldest unsent one.';
GRANT EXECUTE ON FUNCTION api.delivery_metrics() TO app_dispatcher;
