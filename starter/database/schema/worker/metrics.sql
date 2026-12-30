SET ROLE app_worker_command;
CREATE FUNCTION worker.metrics() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
  SELECT to_jsonb(c) FROM app.job_counters c
$$;
COMMENT ON FUNCTION worker.metrics() IS 'Counts of open and failed jobs, and how long the oldest has waited since it was due.';
GRANT EXECUTE ON FUNCTION worker.metrics() TO app_worker;
