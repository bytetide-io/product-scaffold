-- Every accepted event, once. The request key makes a retry return the first result.
CREATE TABLE app.approval_event (
  item_id uuid NOT NULL REFERENCES app.approval ON DELETE CASCADE,
  request_key uuid NOT NULL,
  event text NOT NULL,
  seq integer NOT NULL,
  at timestamptz NOT NULL,
  workflow text GENERATED ALWAYS AS ('approval'::text) STORED,
  version text NOT NULL,
  from_state text NOT NULL,
  to_version text NOT NULL,
  to_state text NOT NULL,
  PRIMARY KEY (item_id, request_key),
  UNIQUE (item_id, seq),
  FOREIGN KEY (workflow, version, from_state, event, to_version, to_state)
    REFERENCES workflow.transition (workflow, version, from_state, event, to_version, to_state)
);
COMMENT ON TABLE app.approval_event IS
  'One row per accepted event, with the state it led to. Inserting one moves the approval.';
SELECT workflow.attach('approval', 'app.approval', 'app.approval_event');
ALTER TABLE app.approval_event ENABLE ROW LEVEL SECURITY;
ALTER TABLE app.approval_event FORCE ROW LEVEL SECURITY;
CREATE POLICY event_owner ON app.approval_event TO app_owner USING (true);
CREATE POLICY event_assigned ON app.approval_event TO app_member_command
  USING (EXISTS (SELECT FROM app.approval a WHERE a.id = item_id));
-- A command names the item, the key and the event. The statechart fills in the rest.
GRANT SELECT, INSERT (item_id, request_key, event) ON app.approval_event TO app_member_command;
CREATE TRIGGER approval_notification AFTER INSERT ON app.approval_event
FOR EACH ROW WHEN (NEW.to_state = 'approved' AND NEW.from_state <> 'approved')
EXECUTE FUNCTION app.enqueue_approval();
