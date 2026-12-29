BEGIN;
SET LOCAL ROLE app_owner;
SET LOCAL search_path = pg_catalog, public, pg_temp;

-- The earlier functions fail on items that are inside a substate.
DO $$ BEGIN
  IF EXISTS (SELECT FROM app.approval a JOIN fsm.state s ON s.statechart_id = a.statechart_id WHERE s.parent_id IS NOT NULL) THEN
    RAISE EXCEPTION 'cannot revert while approvals use a chart with substates';
  END IF;
END $$;

CREATE OR REPLACE FUNCTION app.approval_machine_state(p_shard bigint, p_machine bigint) RETURNS text
LANGUAGE plpgsql STABLE AS $$
DECLARE
  result text;
BEGIN
  SELECT state_id INTO STRICT result FROM fsm.state_machine_state
  WHERE shard_id = p_shard AND state_machine_id = p_machine AND exited_at IS NULL;
  RETURN result;
END;
$$;

CREATE OR REPLACE FUNCTION app.available_events(p_chart bigint, p_state text) RETURNS text[]
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
  SELECT coalesce(array_agg(event::text ORDER BY event::text), '{}') FROM fsm.transition
  WHERE statechart_id = p_chart AND source_state = p_state
$$;

CREATE OR REPLACE FUNCTION app.transition_approval(p_id uuid, p_event text, p_request_key uuid) RETURNS text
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
  -- The one place that decides who may move an approval. Wrappers inherit it.
  PERFORM 1 FROM app.assignment a
  WHERE a.approval_id = p_id AND app.is_assignee(a.tenant_id, a.reviewer) FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'review unavailable' USING ERRCODE = 'PT403';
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

DROP TRIGGER approval_delivery ON app.approval_receipt;
CREATE TRIGGER approval_delivery AFTER INSERT ON app.approval_receipt
FOR EACH ROW WHEN (NEW.event = 'approve' AND NEW.result_state = 'approved')
EXECUTE FUNCTION app.enqueue_approval();
COMMIT;
