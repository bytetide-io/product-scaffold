BEGIN;
SET LOCAL search_path = pg_catalog, pg_temp;
SET LOCAL ROLE app_owner;
CREATE TABLE app.approval (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  title text NOT NULL,
  public_sample boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  workflow text GENERATED ALWAYS AS ('approval'::text) STORED,
  version text NOT NULL,
  state text NOT NULL,
  FOREIGN KEY (workflow, version, state) REFERENCES workflow.state
);
CREATE INDEX approval_state ON app.approval(state, id);
CREATE INDEX approval_version ON app.approval(version, state);
COMMENT ON TABLE app.approval IS 'Something a reviewer must decide on. Its state follows the approval statechart.';
COMMENT ON COLUMN app.approval.public_sample IS 'Anyone may read this approval without signing in.';
COMMENT ON COLUMN app.approval.state IS 'Changes only when an event is recorded in app.approval_event.';

-- Every accepted event, once. The request key makes a retry return the first result.
CREATE TABLE app.approval_event (
  item_id uuid NOT NULL REFERENCES app.approval ON DELETE CASCADE,
  request_key uuid NOT NULL,
  event text NOT NULL,
  seq integer NOT NULL,
  at timestamptz NOT NULL,
  workflow text GENERATED ALWAYS AS ('approval'::text) STORED,
  version text NOT NULL,
  from_state text NOT NULL,
  to_version text NOT NULL,
  to_state text NOT NULL,
  PRIMARY KEY (item_id, request_key),
  UNIQUE (item_id, seq),
  FOREIGN KEY (workflow, version, from_state, event, to_version, to_state)
    REFERENCES workflow.transition (workflow, version, from_state, event, to_version, to_state)
);
COMMENT ON TABLE app.approval_event IS
  'One row per accepted event, with the state it led to. Inserting one moves the approval.';
SELECT workflow.attach('approval', 'app.approval', 'app.approval_event');

-- Explicit grants per tenant, subject and approval.
CREATE TABLE app.assignment (
  approval_id uuid PRIMARY KEY REFERENCES app.approval,
  tenant_id uuid NOT NULL,
  reviewer text NOT NULL CHECK (reviewer <> '')
);
CREATE INDEX assignment_reviewer ON app.assignment(reviewer, (tenant_id::text));
COMMENT ON TABLE app.assignment IS 'The one reviewer, within a tenant, who may see and decide an approval.';

ALTER TABLE app.approval ENABLE ROW LEVEL SECURITY;
ALTER TABLE app.approval FORCE ROW LEVEL SECURITY;
ALTER TABLE app.approval_event ENABLE ROW LEVEL SECURITY;
ALTER TABLE app.approval_event FORCE ROW LEVEL SECURITY;
ALTER TABLE app.assignment ENABLE ROW LEVEL SECURITY;
ALTER TABLE app.assignment FORCE ROW LEVEL SECURITY;
CREATE POLICY approval_owner ON app.approval TO app_owner USING (true);
CREATE POLICY event_owner ON app.approval_event TO app_owner USING (true);
CREATE POLICY assignment_owner ON app.assignment TO app_owner USING (true);

-- Subjects and tenants come from verified JWTs. Missing claims match nothing.
CREATE FUNCTION app.is_assignee(p_tenant uuid, p_reviewer text) RETURNS boolean
LANGUAGE sql STABLE AS $$
  SELECT p_tenant::text = nullif(pg_catalog.current_setting('request.jwt.claims', true), '')::jsonb->>'tenant'
     AND p_reviewer = nullif(pg_catalog.current_setting('request.jwt.claims', true), '')::jsonb->>'sub'
$$;
COMMENT ON FUNCTION app.is_assignee(uuid, text) IS 'Is the signed-in user this reviewer in this tenant?';
GRANT EXECUTE ON FUNCTION app.is_assignee(uuid, text) TO app_member, app_member_command;

-- These policies are the one place that decides who may see and move an approval.
-- Commands inherit them. The array is built once per query and lets PostgreSQL use
-- the index. IN (SELECT ...) would read every approval instead.
CREATE POLICY assignment_self ON app.assignment FOR SELECT TO app_member, app_member_command
  USING (app.is_assignee(tenant_id, reviewer));
CREATE POLICY approval_assigned ON app.approval FOR SELECT TO app_member, app_member_command
  USING (id = ANY (ARRAY(SELECT approval_id FROM app.assignment)));
CREATE POLICY approval_sample ON app.approval FOR SELECT TO app_anon USING (public_sample);
CREATE POLICY event_assigned ON app.approval_event TO app_member_command
  USING (EXISTS (SELECT FROM app.approval a WHERE a.id = item_id));
GRANT SELECT ON app.assignment TO app_member, app_member_command;
GRANT SELECT (id, title, workflow, version, state) ON app.approval TO app_member, app_member_command;
GRANT SELECT (id, title, state) ON app.approval TO app_anon;
-- A command names the item, the key and the event. The statechart fills in the rest.
GRANT SELECT, INSERT (item_id, request_key, event) ON app.approval_event TO app_member_command;

CREATE VIEW api.approvals WITH (security_invoker = true) AS
SELECT id, title, state FROM app.approval;
COMMENT ON VIEW api.approvals IS 'Approvals marked as public samples.';
GRANT SELECT ON api.approvals TO app_anon;
CREATE VIEW api.my_approvals WITH (security_invoker = true) AS
SELECT id, title, state, workflow.available_events(workflow, version, state) AS events FROM app.approval;
COMMENT ON VIEW api.my_approvals IS 'Approvals assigned to the signed-in reviewer, with the events they may send now.';
GRANT SELECT ON api.my_approvals TO app_member;

-- A command belongs to the role it runs as, which may create objects in api only here.
GRANT USAGE, CREATE ON SCHEMA api TO app_member_command;
SET LOCAL ROLE app_member_command;
CREATE FUNCTION api.review(p_id uuid, p_event text, p_request_key uuid) RETURNS text
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
  INSERT INTO app.approval_event(item_id, request_key, event) VALUES (p_id, p_request_key, p_event);
  SELECT to_state FROM app.approval_event WHERE (item_id, request_key) = (p_id, p_request_key);
$$;
COMMENT ON FUNCTION api.review(uuid, text, uuid) IS
  'Send an event such as approve to an assigned approval. Repeat the request key to retry safely.';
GRANT EXECUTE ON FUNCTION api.review(uuid, text, uuid) TO app_member;
SET LOCAL ROLE app_owner;
REVOKE USAGE, CREATE ON SCHEMA api FROM app_member_command;

INSERT INTO app.approval (title, public_sample) VALUES
  ('Review the project brief', true), ('Private approval fixture', false);
COMMIT;
