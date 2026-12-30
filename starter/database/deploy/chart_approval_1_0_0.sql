-- Generated from charts/approval-1.0.0.scxml
BEGIN;
SET LOCAL ROLE app_owner;
INSERT INTO workflow.chart(workflow, version) VALUES ('approval', '1.0.0');
INSERT INTO workflow.state(workflow, version, state, path, is_start, is_final) VALUES
  ('approval', '1.0.0', 'pending', '{pending}'::text[], true, false),
  ('approval', '1.0.0', 'approved', '{approved}'::text[], false, true);
INSERT INTO workflow.transition(workflow, version, from_state, event, to_version, to_state) VALUES
  ('approval', '1.0.0', 'pending', 'approve', '1.0.0', 'approved');
COMMIT;
