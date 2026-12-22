BEGIN;
SET LOCAL ROLE app_owner;
SET LOCAL search_path = pg_catalog, public, pg_temp;

-- The starter uses pg_statecharts' default shard. Locking one approval
-- must serialize all commands for its machine.
ALTER TABLE app.approval
  ADD COLUMN machine_shard bigint GENERATED ALWAYS AS (1) STORED,
  ADD CONSTRAINT approval_machine_unique UNIQUE (machine_id),
  ADD CONSTRAINT approval_machine_fk FOREIGN KEY (machine_shard, machine_id)
    REFERENCES fsm.state_machine(shard_id, id);

-- The original command always returned 'approved'. Preserve that response
-- for existing keys but require an explicit result for every new receipt.
ALTER TABLE app.approval_receipt ADD COLUMN result_state text NOT NULL DEFAULT 'approved';
ALTER TABLE app.approval_receipt ALTER COLUMN result_state DROP DEFAULT;

-- A flat approval chart has exactly one active state. Fail the transaction
-- on missing or ambiguous state instead of acknowledging an invalid result.
CREATE FUNCTION app.approval_machine_state(p_shard bigint, p_machine bigint) RETURNS text
LANGUAGE plpgsql STABLE AS $$
DECLARE
  result text;
BEGIN
  SELECT state_id INTO STRICT result FROM fsm.state_machine_state
  WHERE shard_id = p_shard AND state_machine_id = p_machine AND exited_at IS NULL;
  RETURN result;
END;
$$;

CREATE OR REPLACE FUNCTION app.approval_state(p_id uuid) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp
AS $$
  SELECT app.approval_machine_state(machine_shard, machine_id)
  FROM app.approval WHERE id = p_id AND public_sample
$$;

CREATE OR REPLACE FUNCTION api.approval_event(p_id uuid, p_event text, p_request_key uuid) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public, pg_temp
AS $$
DECLARE
  item app.approval%ROWTYPE;
  prior app.approval_receipt%ROWTYPE;
  result text;
BEGIN
  IF p_request_key IS NULL OR p_event IS NULL THEN
    RAISE EXCEPTION 'event and request key are required' USING ERRCODE = '22004';
  END IF;
  SELECT * INTO item FROM app.approval WHERE id = p_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'approval not found' USING ERRCODE = 'PT404';
  END IF;
  SELECT * INTO prior FROM app.approval_receipt
  WHERE approval_id = p_id AND request_key = p_request_key;
  IF FOUND THEN
    IF prior.event IS DISTINCT FROM p_event THEN
      RAISE EXCEPTION 'request key already used for another event' USING ERRCODE = 'PT409';
    END IF;
    RETURN prior.result_state;
  END IF;

  IF fsm.is_valid_transition(machine_id => item.machine_id, event_name => p_event,
                             shard_id => item.machine_shard) IS NOT TRUE THEN
    RAISE EXCEPTION 'transition refused' USING ERRCODE = 'PT409';
  END IF;
  PERFORM fsm.notify_state_machine(machine_id => item.machine_id, event_name => p_event,
                                   shard_id => item.machine_shard);
  result := app.approval_machine_state(item.machine_shard, item.machine_id);
  INSERT INTO app.approval_receipt (approval_id, request_key, event, result_state)
  VALUES (p_id, p_request_key, p_event, result);
  RETURN result;
END;
$$;
COMMIT;
