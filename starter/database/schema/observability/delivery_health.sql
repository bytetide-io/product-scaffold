CREATE VIEW observability.delivery_health AS SELECT * FROM app.delivery_counters;
COMMENT ON VIEW observability.delivery_health IS 'Queue totals. Ready leaves out retries that wait for their turn.';
GRANT SELECT ON observability.delivery_health TO app_observer;
