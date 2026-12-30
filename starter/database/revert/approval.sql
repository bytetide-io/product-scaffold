BEGIN;
SET LOCAL ROLE app_owner;
-- Never discard decisions during a routine rollback.
LOCK TABLE app.assignment, app.approval_event IN ACCESS EXCLUSIVE MODE;
DO $$ BEGIN
  IF EXISTS (SELECT FROM app.assignment) OR EXISTS (SELECT FROM app.approval_event) THEN
    RAISE EXCEPTION 'preserve assignments and approval history with a forward change';
  END IF;
END $$;
DROP VIEW api.approvals, api.my_approvals;
DROP FUNCTION api.review(uuid, text, uuid);
DROP TABLE app.approval_event, app.assignment, app.approval;
DROP FUNCTION app.is_assignee(uuid, text);
COMMIT;
