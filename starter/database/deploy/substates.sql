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

-- The engine sends done events itself when a substate finishes. A command that
-- sent one for a caller would skip the steps inside that state, so refuse its
-- receipt, which undoes the whole command.
ALTER TABLE app.approval_receipt ADD CONSTRAINT receipt_event_from_caller CHECK (event NOT LIKE 'done.%');

-- Approving can end with any event once a chart has substates, so what counts
-- is the state it reached. A final approved state is reached only once.
DROP TRIGGER approval_delivery ON app.approval_receipt;
CREATE TRIGGER approval_delivery AFTER INSERT ON app.approval_receipt
FOR EACH ROW WHEN (NEW.result_state = 'approved')
EXECUTE FUNCTION app.enqueue_approval();
COMMIT;
