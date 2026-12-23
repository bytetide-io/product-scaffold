-- Generated from charts/approval-1.0.0.scxml
BEGIN;
SELECT 1 / (count(*) = 2)::int FROM fsm.state WHERE statechart_id = (SELECT id FROM fsm.statechart WHERE name = 'approval' AND version = fsm.to_semver('1.0.0'));
WITH actual AS (SELECT id, is_initial, is_final FROM fsm.state WHERE statechart_id = (SELECT id FROM fsm.statechart WHERE name = 'approval' AND version = fsm.to_semver('1.0.0')) AND parent_id IS NULL AND cardinality(on_entry) = 0 AND cardinality(on_exit) = 0), expected AS (VALUES ('pending',true,false), ('approved',false,true))
SELECT 1 / (NOT EXISTS ((TABLE actual EXCEPT TABLE expected) UNION ALL (TABLE expected EXCEPT TABLE actual)))::int;
WITH actual AS (SELECT source_state, event, target_state FROM fsm.transition WHERE statechart_id = (SELECT id FROM fsm.statechart WHERE name = 'approval' AND version = fsm.to_semver('1.0.0'))), expected AS (VALUES ('pending','approve','approved'))
SELECT 1 / (NOT EXISTS ((TABLE actual EXCEPT TABLE expected) UNION ALL (TABLE expected EXCEPT TABLE actual)))::int;
ROLLBACK;
