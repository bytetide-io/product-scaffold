BEGIN;
SET LOCAL ROLE app_owner;
SET LOCAL search_path = pg_catalog, public, pg_temp;

-- The engine stays the source of truth. The approval carries a copy of the
-- active state, so lists can filter on an index instead of one lookup per row.
ALTER TABLE app.approval ADD COLUMN state text;
LOCK TABLE fsm.state_machine_state IN SHARE ROW EXCLUSIVE MODE;
UPDATE app.approval SET state = app.approval_machine_state(machine_shard, machine_id);
ALTER TABLE app.approval ALTER COLUMN state SET NOT NULL;
CREATE INDEX approval_state ON app.approval(state, id);

-- Always take the state from the engine, even if a statement supplies another.
CREATE OR REPLACE FUNCTION app.set_approval_chart() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $$
BEGIN
  SELECT statechart_id INTO NEW.statechart_id FROM fsm.state_machine
  WHERE shard_id = 1 AND id = NEW.machine_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'approval machine does not exist' USING ERRCODE = '23503';
  END IF;
  NEW.state := app.approval_machine_state(1, NEW.machine_id);
  RETURN NEW;
END;
$$;
DROP TRIGGER set_approval_chart ON app.approval;
CREATE TRIGGER set_approval_chart BEFORE INSERT OR UPDATE OF machine_id, state ON app.approval
FOR EACH ROW EXECUTE FUNCTION app.set_approval_chart();

CREATE FUNCTION app.sync_approval_state() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $$
BEGIN
  UPDATE app.approval SET state = NEW.state_id
  WHERE machine_shard = NEW.shard_id AND machine_id = NEW.state_machine_id;
  RETURN NULL;
END;
$$;
CREATE TRIGGER sync_approval_state AFTER INSERT OR UPDATE ON fsm.state_machine_state
FOR EACH ROW WHEN (NEW.exited_at IS NULL) EXECUTE FUNCTION app.sync_approval_state();

CREATE OR REPLACE VIEW api.approvals WITH (security_invoker = true) AS
SELECT id, title, state FROM app.approval;
GRANT SELECT (state) ON app.approval TO app_anon;
DROP FUNCTION app.approval_state(uuid);
COMMIT;
