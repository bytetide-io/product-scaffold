CREATE VIEW observability.failed_deliveries AS
SELECT workflow, item_id, delivery_id, created_at, attempts
FROM observability.deliveries WHERE status = 'failed';
COMMENT ON VIEW observability.failed_deliveries IS 'Notifications that ran out of retries or were refused.';
GRANT SELECT ON observability.failed_deliveries TO app_observer;
