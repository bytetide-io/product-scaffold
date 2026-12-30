BEGIN;
SET LOCAL ROLE app_owner;
-- Never discard queued or historical work during a routine rollback.
LOCK TABLE app.delivery IN ACCESS EXCLUSIVE MODE;
DO $$ BEGIN
  IF EXISTS (SELECT FROM app.delivery) THEN
    RAISE EXCEPTION 'preserve delivery history with a forward change';
  END IF;
END $$;
DROP FUNCTION api.claim_delivery(), api.finish_delivery(uuid, uuid, integer), api.delivery_metrics();
DROP TRIGGER approval_delivery ON app.approval_event;
DROP FUNCTION app.enqueue_approval();
DROP VIEW app.delivery_counters;
DROP TABLE app.delivery_attempt, app.delivery;
DELETE FROM app.feature WHERE name = 'deliveries';
REVOKE SELECT ON app.feature FROM app_dispatcher_command;
DROP POLICY feature_command ON app.feature;
COMMIT;
