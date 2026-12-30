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
ALTER TABLE app.approval ENABLE ROW LEVEL SECURITY;
ALTER TABLE app.approval FORCE ROW LEVEL SECURITY;
CREATE POLICY approval_owner ON app.approval TO app_owner USING (true);
-- This policy and assignment_self decide who may see and move an approval. Commands
-- inherit them. The array is built once per query and lets PostgreSQL use the index.
-- IN (SELECT ...) would read every approval instead.
CREATE POLICY approval_assigned ON app.approval FOR SELECT TO app_member, app_member_command
  USING (id = ANY (ARRAY(SELECT approval_id FROM app.assignment)));
CREATE POLICY approval_sample ON app.approval FOR SELECT TO app_anon USING (public_sample);
GRANT SELECT (id, title, workflow, version, state) ON app.approval TO app_member, app_member_command;
GRANT SELECT (id, title, state) ON app.approval TO app_anon;
