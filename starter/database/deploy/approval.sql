BEGIN;
SET LOCAL search_path = pg_catalog, public, pg_temp;

INSERT INTO fsm.statechart(name, version) VALUES ('approval', fsm.to_semver('1.0.0'));
INSERT INTO fsm.state(statechart_id, id, name, is_initial, is_final)
SELECT c.id, s.id, s.id, s.is_initial, s.is_final
FROM fsm.statechart c
CROSS JOIN (VALUES ('pending', true, false), ('approved', false, true)) s(id, is_initial, is_final)
WHERE c.name = 'approval';
INSERT INTO fsm.transition(statechart_id, event, source_state, target_state)
SELECT id, 'approve', 'pending', 'approved' FROM fsm.statechart WHERE name = 'approval';

SET LOCAL ROLE app_owner;
CREATE TABLE app.approval (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  title text NOT NULL,
  public_sample boolean NOT NULL DEFAULT false,
  machine_id bigint NOT NULL
);
ALTER TABLE app.approval ENABLE ROW LEVEL SECURITY;
ALTER TABLE app.approval FORCE ROW LEVEL SECURITY;
CREATE POLICY approval_owner ON app.approval TO app_owner USING (true);
CREATE POLICY approval_sample ON app.approval FOR SELECT TO app_anon USING (public_sample);

CREATE TABLE app.approval_receipt (
  approval_id uuid NOT NULL REFERENCES app.approval(id),
  request_key uuid NOT NULL,
  event text NOT NULL,
  PRIMARY KEY (approval_id, request_key)
);
ALTER TABLE app.approval_receipt ENABLE ROW LEVEL SECURITY;
ALTER TABLE app.approval_receipt FORCE ROW LEVEL SECURITY;
CREATE POLICY receipt_owner ON app.approval_receipt TO app_owner USING (true);

-- SECURITY DEFINER reads only the already-authorized view row's state. The
-- public role cannot use it to enumerate machines outside that view.
CREATE FUNCTION app.approval_state(p_id uuid) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp
AS $$
  SELECT active.state_id
    FROM app.approval a
    JOIN fsm.state_machine_state active ON active.state_machine_id = a.machine_id
   WHERE a.id = p_id AND a.public_sample
     AND active.exited_at IS NULL
$$;
GRANT EXECUTE ON FUNCTION app.approval_state(uuid) TO app_anon;
CREATE VIEW api.approvals WITH (security_invoker = true) AS
SELECT id, title, app.approval_state(id) AS state FROM app.approval;
GRANT SELECT (id, title) ON app.approval TO app_anon;
GRANT SELECT ON api.approvals TO app_anon;

CREATE FUNCTION api.approval_event(p_id uuid, p_event text, p_request_key uuid) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  machine bigint;
  prior_event text;
BEGIN
  IF p_request_key IS NULL OR p_event IS NULL THEN
    RAISE EXCEPTION 'event and request key are required' USING ERRCODE = '22004';
  END IF;
  SELECT machine_id INTO machine FROM app.approval WHERE id = p_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'approval not found' USING ERRCODE = 'PT404';
  END IF;
  SELECT event INTO prior_event FROM app.approval_receipt
  WHERE approval_id = p_id AND request_key = p_request_key;
  IF FOUND THEN
    IF prior_event IS DISTINCT FROM p_event THEN
      RAISE EXCEPTION 'request key already used for another event' USING ERRCODE = 'PT409';
    END IF;
    RETURN 'approved';
  END IF;
  IF NOT coalesce(fsm.is_valid_transition(machine_id => machine, event_name => p_event), false) THEN
    RAISE EXCEPTION 'transition refused' USING ERRCODE = 'PT409';
  END IF;
  PERFORM fsm.notify_state_machine(machine_id => machine, event_name => p_event);
  INSERT INTO app.approval_receipt VALUES (p_id, p_request_key, p_event);
  RETURN 'approved';
END;
$$;
GRANT EXECUTE ON FUNCTION api.approval_event(uuid, text, uuid) TO app_reviewer;

INSERT INTO app.approval (title, public_sample, machine_id)
SELECT 'Review the project brief', true, id FROM fsm.start_machine_with_latest_statechart('approval');
INSERT INTO app.approval (title, machine_id)
SELECT 'Private approval fixture', id FROM fsm.start_machine_with_latest_statechart('approval');
COMMIT;
