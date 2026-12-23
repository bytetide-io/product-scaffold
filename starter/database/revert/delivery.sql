BEGIN;
SET LOCAL ROLE app_owner;
-- Never discard queued or historical work during a routine rollback.
LOCK TABLE app.assignment, app.delivery IN ACCESS EXCLUSIVE MODE;
DO $$ BEGIN
  IF EXISTS (SELECT FROM app.delivery) OR EXISTS (SELECT FROM app.assignment) THEN
    RAISE EXCEPTION 'preserve delivery history and assignments with a forward change';
  END IF;
END $$;
DROP TRIGGER approval_delivery ON app.approval_receipt;
DROP FUNCTION app.enqueue_approval(), api.claim_delivery(), api.finish_delivery(uuid,uuid,integer),
  api.delivery_metrics(), api.review(uuid,text,uuid);
DROP TABLE app.delivery_attempt, app.delivery, app.assignment;
REVOKE USAGE ON SCHEMA api FROM app_member, app_dispatcher;
COMMIT;
