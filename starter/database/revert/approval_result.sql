BEGIN;
SET LOCAL ROLE app_owner;
SET LOCAL search_path = pg_catalog, public, pg_temp;
CREATE OR REPLACE FUNCTION app.approval_state(p_id uuid) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp
AS $$
  SELECT active.state_id
    FROM app.approval a
    JOIN fsm.state_machine_state active ON active.state_machine_id = a.machine_id
   WHERE a.id = p_id AND a.public_sample
     AND active.exited_at IS NULL
$$;
CREATE OR REPLACE FUNCTION api.approval_event(p_id uuid, p_event text, p_request_key uuid) RETURNS text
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
DROP FUNCTION app.approval_machine_state(bigint, bigint);
ALTER TABLE app.approval_receipt DROP COLUMN result_state;
ALTER TABLE app.approval
  DROP CONSTRAINT approval_machine_fk,
  DROP CONSTRAINT approval_machine_unique,
  DROP COLUMN machine_shard;
COMMIT;
