\pset pager off
\d+ app.approval
\d+ app.delivery
\dp api.*
\df+ api.*
SELECT application_name, state, wait_event_type, count(*) FROM pg_stat_activity
WHERE datname=current_database() GROUP BY 1,2,3;
SELECT deadlocks, xact_commit, xact_rollback, temp_bytes FROM pg_stat_database WHERE datname=current_database();
SELECT event, result_state, count(*) FROM app.approval_receipt GROUP BY 1,2;
SELECT c.name, c.version, t.source_state, t.event, t.target_state
FROM fsm.statechart c JOIN fsm.transition t ON c.id=t.statechart_id
WHERE c.name='approval' ORDER BY c.version,t.source_state,t.event;
SELECT state, count(*) FROM app.approval GROUP BY 1;
SELECT api.delivery_metrics();
SELECT id,approval_id,status,attempts,due_at FROM app.delivery
WHERE status <> 'sent' ORDER BY due_at LIMIT 20;
