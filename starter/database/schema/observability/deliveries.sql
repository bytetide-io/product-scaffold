CREATE VIEW observability.deliveries AS
SELECT 'approval'::text AS workflow, approval_id AS item_id, id AS delivery_id, created_at, status, attempts,
       CASE WHEN status IN ('pending','leased') THEN due_at END AS due_at
FROM app.delivery;
COMMENT ON VIEW observability.deliveries IS 'Notifications with their status and next due time.';
GRANT SELECT ON observability.deliveries TO app_observer;
