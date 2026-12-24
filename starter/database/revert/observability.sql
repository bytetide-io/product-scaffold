BEGIN;
REVOKE EXECUTE ON FUNCTION api.delivery_metrics() FROM app_owner;
SET LOCAL ROLE app_owner;
DROP VIEW observability.active_machines, observability.failed_deliveries,
          observability.delivery_health, observability.machine_events, observability.delivery_attempts;
DROP VIEW observability.state_durations, observability.deliveries;
DROP FUNCTION observability.queue_counters();
DROP SCHEMA observability;
COMMIT;
