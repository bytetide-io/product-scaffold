BEGIN;
SET LOCAL ROLE app_owner;
-- Never discard queued or historical work during a routine rollback.
LOCK TABLE app.job IN ACCESS EXCLUSIVE MODE;
DO $$ BEGIN
  IF EXISTS (SELECT FROM app.job WHERE kind = 'approval_notification') THEN
    RAISE EXCEPTION 'preserve notification history with a forward change';
  END IF;
END $$;
DROP TRIGGER approval_notification ON app.approval_event;
DROP FUNCTION app.enqueue_approval();
DELETE FROM app.job_kind WHERE kind = 'approval_notification';
DELETE FROM app.feature WHERE name = 'approval_notification';
COMMIT;
