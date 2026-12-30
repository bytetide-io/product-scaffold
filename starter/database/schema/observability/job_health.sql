CREATE VIEW observability.job_health AS SELECT * FROM app.job_counters;
COMMENT ON VIEW observability.job_health IS 'Queue totals. Ready leaves out retries that wait for their turn.';
GRANT SELECT ON observability.job_health TO app_observer;
