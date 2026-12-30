BEGIN;
SET LOCAL ROLE app_owner;
-- With IN (SELECT ...) PostgreSQL reads every approval and checks each one. An
-- array is built once, so the reader's approvals come straight from the index.
ALTER POLICY approval_assigned ON app.approval
  USING (id = ANY (ARRAY(SELECT approval_id FROM app.assignment)));

-- These run as the owner of every table. Say what stops a caller who should not.
COMMENT ON FUNCTION app.transition_approval(uuid, text, uuid) IS
  'Moves an approval. Owner rights reviewed: it checks the assignment before it reads or writes anything else.';
COMMENT ON FUNCTION app.available_events(bigint, text) IS
  'Events a state accepts. Owner rights reviewed: it reads only statechart definitions.';
COMMENT ON FUNCTION observability.queue_counters() IS
  'Counters for operators. Owner rights reviewed: it returns totals only.';
COMMIT;
