-- make charts-generate writes these rows from charts/*.scxml. An item always has one
-- stored state. With parallel states that is a combination such as legal_done+finance_open.
-- Substates are already resolved: each event leads from one stored state to the next.
-- A deployed version never changes.
CREATE TABLE workflow.chart (
  workflow text NOT NULL,
  version text NOT NULL CHECK (version ~ '^(0|[1-9]\d{0,5})\.(0|[1-9]\d{0,5})\.(0|[1-9]\d{0,5})$'),
  PRIMARY KEY (workflow, version)
);
COMMENT ON TABLE workflow.chart IS 'Every deployed version of every statechart. New items use the highest version.';
ALTER TABLE workflow.chart ENABLE ROW LEVEL SECURITY;
ALTER TABLE workflow.chart FORCE ROW LEVEL SECURITY;
CREATE POLICY chart_owner ON workflow.chart TO app_owner USING (true);
