BEGIN;
SET LOCAL search_path = pg_catalog, public, pg_temp;
ALTER FUNCTION api.review(uuid, text, uuid) OWNER TO app_owner;
ALTER FUNCTION api.claim_delivery() OWNER TO app_owner;
ALTER FUNCTION api.finish_delivery(uuid, uuid, integer) OWNER TO app_owner;
ALTER FUNCTION api.delivery_metrics() OWNER TO app_owner;
GRANT USAGE ON SCHEMA api TO app_reviewer;
SET LOCAL ROLE app_owner;
DROP POLICY delivery_command ON app.delivery;
DROP POLICY attempt_command ON app.delivery_attempt;
REVOKE ALL ON app.delivery, app.delivery_attempt FROM app_dispatcher_command;
CREATE FUNCTION api.approval_event(p_id uuid, p_event text, p_request_key uuid) RETURNS text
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
GRANT EXECUTE ON FUNCTION api.approval_event(uuid, text, uuid) TO app_reviewer;
CREATE OR REPLACE FUNCTION api.review(p_id uuid, p_event text, p_request_key uuid) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE
  claims jsonb := nullif(current_setting('request.jwt.claims', true),'')::jsonb;
BEGIN
  PERFORM 1 FROM app.assignment WHERE approval_id = p_id
    AND tenant_id::text = claims->>'tenant' AND reviewer = claims->>'sub' FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'review unavailable' USING ERRCODE = 'PT403';
  END IF;
  RETURN api.approval_event(p_id,p_event,p_request_key);
END;
$$;
DROP FUNCTION app.transition_approval(uuid, text, uuid);
DROP VIEW api.my_approvals;
DROP FUNCTION app.available_events(bigint, text);
REVOKE SELECT (id, title, state, statechart_id) ON app.approval FROM app_member, app_member_command;
REVOKE SELECT ON app.assignment FROM app_member, app_member_command;
DROP POLICY approval_assigned ON app.approval;
DROP POLICY assignment_self ON app.assignment;
DROP INDEX app.assignment_reviewer;
DROP FUNCTION app.is_assignee(uuid, text);
REVOKE USAGE ON SCHEMA app FROM app_member_command, app_dispatcher_command;
COMMIT;
