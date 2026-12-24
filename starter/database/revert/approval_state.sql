BEGIN;
DROP TRIGGER sync_approval_state ON fsm.state_machine_state;
SET LOCAL ROLE app_owner;
SET LOCAL search_path = pg_catalog, public, pg_temp;
CREATE FUNCTION app.approval_state(p_id uuid) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp
AS $$
  SELECT app.approval_machine_state(machine_shard, machine_id)
  FROM app.approval WHERE id = p_id AND public_sample
$$;

GRANT EXECUTE ON FUNCTION app.approval_state(uuid) TO app_anon;
CREATE OR REPLACE VIEW api.approvals WITH (security_invoker = true) AS
SELECT id, title, app.approval_state(id) AS state FROM app.approval;
DROP FUNCTION app.sync_approval_state();
DROP TRIGGER set_approval_chart ON app.approval;
CREATE OR REPLACE FUNCTION app.set_approval_chart() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $$
BEGIN
  SELECT statechart_id INTO NEW.statechart_id FROM fsm.state_machine
  WHERE shard_id = 1 AND id = NEW.machine_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'approval machine does not exist' USING ERRCODE = '23503';
  END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER set_approval_chart BEFORE INSERT OR UPDATE OF machine_id ON app.approval
FOR EACH ROW EXECUTE FUNCTION app.set_approval_chart();
ALTER TABLE app.approval DROP COLUMN state;
COMMIT;
