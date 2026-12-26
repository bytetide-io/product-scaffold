BEGIN;
SET LOCAL search_path = pg_catalog, public, pg_temp;
SET LOCAL ROLE app_owner;

-- API commands used to run as app_owner, whose policies allow every row. One
-- command without a check could expose everything. They now run as roles that
-- own no tables, so row-level security limits what a careless command can do.
GRANT USAGE ON SCHEMA app TO app_member_command, app_dispatcher_command;

-- Subjects and tenants come from verified JWTs. Missing claims match nothing.
CREATE FUNCTION app.is_assignee(p_tenant uuid, p_reviewer text) RETURNS boolean
LANGUAGE sql STABLE AS $$
  SELECT p_tenant::text = nullif(pg_catalog.current_setting('request.jwt.claims', true), '')::jsonb->>'tenant'
     AND p_reviewer = nullif(pg_catalog.current_setting('request.jwt.claims', true), '')::jsonb->>'sub'
$$;
GRANT EXECUTE ON FUNCTION app.is_assignee(uuid, text) TO app_member, app_member_command;
CREATE INDEX assignment_reviewer ON app.assignment(reviewer, (tenant_id::text));

CREATE POLICY assignment_self ON app.assignment FOR SELECT TO app_member, app_member_command
  USING (app.is_assignee(tenant_id, reviewer));
CREATE POLICY approval_assigned ON app.approval FOR SELECT TO app_member, app_member_command
  USING (id IN (SELECT approval_id FROM app.assignment));
GRANT SELECT ON app.assignment TO app_member, app_member_command;
GRANT SELECT (id, title, state, statechart_id) ON app.approval TO app_member, app_member_command;

-- Lets the page offer only events the chart accepts. The command checks again.
CREATE FUNCTION app.available_events(p_chart bigint, p_state text) RETURNS text[]
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
  SELECT coalesce(array_agg(event::text ORDER BY event::text), '{}') FROM fsm.transition
  WHERE statechart_id = p_chart AND source_state = p_state
$$;
GRANT EXECUTE ON FUNCTION app.available_events(bigint, text) TO app_member;
CREATE VIEW api.my_approvals WITH (security_invoker = true) AS
SELECT id, title, state, app.available_events(statechart_id, state) AS events FROM app.approval;
GRANT SELECT ON api.my_approvals TO app_member;

CREATE FUNCTION app.transition_approval(p_id uuid, p_event text, p_request_key uuid) RETURNS text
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
GRANT EXECUTE ON FUNCTION app.transition_approval(uuid, text, uuid) TO app_member_command;

CREATE OR REPLACE FUNCTION api.review(p_id uuid, p_event text, p_request_key uuid) RETURNS text
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
  SELECT app.transition_approval(p_id, p_event, p_request_key)
$$;
-- This command had no assignment check of its own.
DROP FUNCTION api.approval_event(uuid, text, uuid);

-- The dispatcher works on the whole queue, but on nothing else.
CREATE POLICY delivery_command ON app.delivery TO app_dispatcher_command USING (true);
CREATE POLICY attempt_command ON app.delivery_attempt TO app_dispatcher_command USING (true);
GRANT SELECT, UPDATE ON app.delivery TO app_dispatcher_command;
GRANT SELECT, INSERT, UPDATE ON app.delivery_attempt TO app_dispatcher_command;

REVOKE USAGE ON SCHEMA api FROM app_reviewer;
-- PostgreSQL lets a function change hands only if its new owner may create
-- objects in the schema. Take that right away again before committing.
GRANT CREATE ON SCHEMA api TO app_member_command, app_dispatcher_command;
RESET ROLE;
ALTER FUNCTION api.review(uuid, text, uuid) OWNER TO app_member_command;
ALTER FUNCTION api.claim_delivery() OWNER TO app_dispatcher_command;
ALTER FUNCTION api.finish_delivery(uuid, uuid, integer) OWNER TO app_dispatcher_command;
ALTER FUNCTION api.delivery_metrics() OWNER TO app_dispatcher_command;
SET LOCAL ROLE app_owner;
REVOKE CREATE ON SCHEMA api FROM app_member_command, app_dispatcher_command;
COMMIT;
