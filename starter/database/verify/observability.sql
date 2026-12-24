BEGIN;
SET LOCAL ROLE app_observer;
SELECT * FROM observability.delivery_health;
SELECT * FROM observability.active_machines LIMIT 1;
SELECT * FROM observability.machine_events LIMIT 1;
SELECT * FROM observability.failed_deliveries LIMIT 1;
SELECT * FROM observability.delivery_attempts LIMIT 1;
ROLLBACK;
