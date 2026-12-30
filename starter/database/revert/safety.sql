BEGIN;
SET LOCAL ROLE app_owner;
COMMENT ON FUNCTION observability.queue_counters() IS NULL;
COMMENT ON FUNCTION app.available_events(bigint, text) IS NULL;
COMMENT ON FUNCTION app.transition_approval(uuid, text, uuid) IS NULL;
ALTER POLICY approval_assigned ON app.approval
  USING (id IN (SELECT approval_id FROM app.assignment));
COMMIT;
