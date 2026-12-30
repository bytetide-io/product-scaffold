BEGIN;
SET LOCAL ROLE app_owner;
DROP VIEW observability.delivery_health, observability.failed_deliveries, observability.delivery_attempts,
  observability.deliveries, observability.active_items, observability.state_durations,
  observability.item_events, observability.items;
DROP SCHEMA observability;
COMMIT;
