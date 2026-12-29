BEGIN;
SET LOCAL ROLE app_owner;
SET LOCAL search_path = pg_catalog, public, pg_temp;

-- A state with substates stays active together with the substate an item is in.
-- The approval's state is the innermost one. Fail on none or several, which
-- would mean a broken machine or a parallel state.
CREATE OR REPLACE FUNCTION app.approval_machine_state(p_shard bigint, p_machine bigint) RETURNS text
LANGUAGE plpgsql STABLE AS $$
DECLARE
  result text;
BEGIN
  SELECT active.state_id INTO STRICT result FROM fsm.state_machine_state active
  WHERE active.shard_id = p_shard AND active.state_machine_id = p_machine AND active.exited_at IS NULL
    AND NOT EXISTS (
      SELECT FROM fsm.state_machine_state deeper
      JOIN fsm.state s ON (s.statechart_id, s.id) = (deeper.statechart_id, deeper.state_id)
      WHERE deeper.shard_id = p_shard AND deeper.state_machine_id = p_machine AND deeper.exited_at IS NULL
        AND s.parent_id = active.state_id);
  RETURN result;
END;
$$;

-- An item also accepts the events of every state around the one it is in.
CREATE OR REPLACE FUNCTION app.available_events(p_chart bigint, p_state text) RETURNS text[]
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
  WITH RECURSIVE around AS (
    SELECT id, parent_id FROM fsm.state WHERE statechart_id = p_chart AND id = p_state
    UNION ALL
    SELECT s.id, s.parent_id FROM fsm.state s JOIN around ON s.id = around.parent_id WHERE s.statechart_id = p_chart
  )
  SELECT coalesce(array_agg(event::text ORDER BY event::text), '{}') FROM fsm.transition
  WHERE statechart_id = p_chart AND source_state IN (SELECT id FROM around) AND event NOT LIKE 'done.%'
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

  -- The engine sends done events itself when a substate finishes. A caller who
  -- could send one would skip the steps inside that state.
  IF p_event LIKE 'done.%' OR fsm.is_valid_transition(machine_id => item.machine_id, event_name => p_event,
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

-- Approving can end with any event once a chart has substates, so what counts
-- is the state it reached. A final approved state is reached only once.
DROP TRIGGER approval_delivery ON app.approval_receipt;
CREATE TRIGGER approval_delivery AFTER INSERT ON app.approval_receipt
FOR EACH ROW WHEN (NEW.result_state = 'approved')
EXECUTE FUNCTION app.enqueue_approval();
COMMIT;
