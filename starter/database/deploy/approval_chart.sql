BEGIN;
SET LOCAL search_path = pg_catalog, public, pg_temp;

-- Keep the machine, its active states and the approval on the same chart.
-- Composite keys also protect against later changes to the engine rows.
ALTER TABLE fsm.statechart ADD CONSTRAINT chart_id_name UNIQUE (id, name);
ALTER TABLE fsm.state_machine ADD CONSTRAINT machine_chart_key UNIQUE (shard_id, id, statechart_id);
ALTER TABLE fsm.state_machine_state ADD CONSTRAINT machine_state_chart_fk
  FOREIGN KEY (shard_id, state_machine_id, statechart_id)
  REFERENCES fsm.state_machine(shard_id, id, statechart_id) ON DELETE CASCADE;

SET LOCAL ROLE app_owner;
ALTER TABLE app.approval
  ADD COLUMN statechart_id bigint,
  ADD COLUMN chart_name text GENERATED ALWAYS AS ('approval'::text) STORED;
UPDATE app.approval a SET statechart_id = m.statechart_id
FROM fsm.state_machine m WHERE (m.shard_id, m.id) = (a.machine_shard, a.machine_id);
ALTER TABLE app.approval
  ALTER COLUMN statechart_id SET NOT NULL,
  DROP CONSTRAINT approval_machine_fk,
  ADD CONSTRAINT approval_machine_fk FOREIGN KEY (machine_shard, machine_id, statechart_id)
    REFERENCES fsm.state_machine(shard_id, id, statechart_id),
  ADD CONSTRAINT approval_chart_fk FOREIGN KEY (statechart_id, chart_name)
    REFERENCES fsm.statechart(id, name);

-- Preserve the existing insert contract. Generated machine_shard is unavailable
-- in a BEFORE trigger, so look up the starter's fixed shard explicitly.
CREATE FUNCTION app.set_approval_chart() RETURNS trigger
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
COMMIT;
