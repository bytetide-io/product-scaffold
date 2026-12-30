CREATE VIEW observability.delivery_attempts AS
SELECT delivery_id, started_at, ended_at, http_status,
       CASE WHEN ended_at IS NULL THEN 'open'
            WHEN http_status IS NULL THEN 'expired'
            WHEN http_status = 0 THEN 'transport_error'
            ELSE 'response' END AS result
FROM app.delivery_attempt;
COMMENT ON VIEW observability.delivery_attempts IS 'Tries at sending each notification and how they ended.';
GRANT SELECT ON observability.delivery_attempts TO app_observer;
