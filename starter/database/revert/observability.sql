BEGIN;
SET LOCAL ROLE app_owner;
DROP VIEW observability.job_health, observability.failed_jobs, observability.job_attempts,
  observability.jobs, observability.active_items, observability.state_durations,
  observability.item_events, observability.items;
DROP SCHEMA observability;
COMMIT;
