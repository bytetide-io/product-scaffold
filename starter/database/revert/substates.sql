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

ALTER TABLE app.approval_receipt DROP CONSTRAINT receipt_event_from_caller;

DROP TRIGGER approval_delivery ON app.approval_receipt;
CREATE TRIGGER approval_delivery AFTER INSERT ON app.approval_receipt
FOR EACH ROW WHEN (NEW.event = 'approve' AND NEW.result_state = 'approved')
EXECUTE FUNCTION app.enqueue_approval();
COMMIT;
