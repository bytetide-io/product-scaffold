CREATE TABLE workflow.transition (
  workflow text NOT NULL,
  version text NOT NULL,
  from_state text NOT NULL,
  event text NOT NULL,
  to_version text NOT NULL,
  to_state text NOT NULL,
  PRIMARY KEY (workflow, version, from_state, event),
  UNIQUE (workflow, version, from_state, event, to_version, to_state),
  FOREIGN KEY (workflow, version, from_state) REFERENCES workflow.state,
  FOREIGN KEY (workflow, to_version, to_state) REFERENCES workflow.state,
  -- Chart events are simple names, so nobody can send an upgrade by accident.
  CHECK ((to_version <> version) = (event LIKE 'upgrade.%'))
);
COMMENT ON TABLE workflow.transition IS
  'Which event leads from a state to which other state. Upgrades to another version are transitions too.';
ALTER TABLE workflow.transition ENABLE ROW LEVEL SECURITY;
ALTER TABLE workflow.transition FORCE ROW LEVEL SECURITY;
CREATE POLICY transition_owner ON workflow.transition TO app_owner USING (true);
-- Definitions hold no product data. Offering events and resolving them needs only these.
CREATE POLICY transition_read ON workflow.transition FOR SELECT TO app_member, app_member_command USING (true);
GRANT SELECT ON workflow.transition TO app_member, app_member_command;
