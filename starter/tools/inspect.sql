\pset pager off
\d+ app.approval
\d+ app.delivery
\dp api.*
\df+ api.*
SELECT c.name, c.version, t.source_state, t.event, t.target_state
FROM fsm.statechart c JOIN fsm.transition t ON c.id=t.statechart_id
WHERE c.name='approval' ORDER BY c.version,t.source_state,t.event;
SELECT api.delivery_metrics();
SELECT id,approval_id,status,attempts,due_at FROM app.delivery
WHERE status <> 'sent' ORDER BY due_at LIMIT 20;
