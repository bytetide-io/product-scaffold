-- Generated from charts/approval-1.0.0.scxml
BEGIN;
WITH actual AS (SELECT workflow, version, state, active, is_start, is_final FROM workflow.state WHERE (workflow, version) = ('approval', '1.0.0')), expected AS (VALUES
  ('approval', '1.0.0', 'pending', ARRAY['pending'], true, false),
  ('approval', '1.0.0', 'approved', ARRAY['approved'], false, true))
SELECT 1 / (NOT EXISTS ((TABLE actual EXCEPT TABLE expected) UNION ALL (TABLE expected EXCEPT TABLE actual)))::int;
WITH actual AS (SELECT workflow, version, from_state, event, to_version, to_state FROM workflow.transition WHERE (workflow, version) = ('approval', '1.0.0') AND to_version = version), expected AS (VALUES
  ('approval', '1.0.0', 'pending', 'approve', '1.0.0', 'approved'))
SELECT 1 / (NOT EXISTS ((TABLE actual EXCEPT TABLE expected) UNION ALL (TABLE expected EXCEPT TABLE actual)))::int;
ROLLBACK;
