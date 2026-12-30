CREATE TABLE workflow.state (
  workflow text NOT NULL,
  version text NOT NULL,
  state text NOT NULL,
  active text[] NOT NULL CHECK (cardinality(active) > 0),
  is_start boolean NOT NULL,
  is_final boolean NOT NULL,
  PRIMARY KEY (workflow, version, state),
  FOREIGN KEY (workflow, version) REFERENCES workflow.chart
);
CREATE UNIQUE INDEX state_one_start ON workflow.state(workflow, version) WHERE is_start;
COMMENT ON TABLE workflow.state IS 'States an item can be in. Active lists every chart state that holds then, including the states around the innermost ones.';
ALTER TABLE workflow.state ENABLE ROW LEVEL SECURITY;
ALTER TABLE workflow.state FORCE ROW LEVEL SECURITY;
CREATE POLICY state_owner ON workflow.state TO app_owner USING (true);
CREATE POLICY state_read ON workflow.state FOR SELECT TO app_member, app_member_command USING (true);
GRANT SELECT ON workflow.state TO app_member, app_member_command;
