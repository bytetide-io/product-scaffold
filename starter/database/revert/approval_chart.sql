BEGIN;
DROP TRIGGER set_approval_chart ON app.approval;
DROP FUNCTION app.set_approval_chart();
ALTER TABLE app.approval
  DROP CONSTRAINT approval_chart_fk,
  DROP CONSTRAINT approval_machine_fk,
  DROP COLUMN chart_name,
  DROP COLUMN statechart_id,
  ADD CONSTRAINT approval_machine_fk FOREIGN KEY (machine_shard, machine_id)
    REFERENCES fsm.state_machine(shard_id, id);
ALTER TABLE fsm.state_machine_state DROP CONSTRAINT machine_state_chart_fk;
ALTER TABLE fsm.state_machine DROP CONSTRAINT machine_chart_key;
ALTER TABLE fsm.statechart DROP CONSTRAINT chart_id_name;
COMMIT;
