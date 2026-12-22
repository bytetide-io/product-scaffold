BEGIN;
DROP VIEW api.approvals;
DROP FUNCTION api.approval_event(uuid, text, uuid);
DROP FUNCTION app.approval_state(uuid);
DROP TABLE app.approval_receipt;
DROP TABLE app.approval;
DELETE FROM fsm.state_machine WHERE statechart_id IN (SELECT id FROM fsm.statechart WHERE name = 'approval');
DELETE FROM fsm.statechart WHERE name = 'approval';
COMMIT;
