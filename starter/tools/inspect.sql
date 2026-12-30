\pset pager off
\d+ app.approval
\d+ app.approval_event
\d+ app.job_kind
\d+ app.job
\dp api.*
\df+ api.*
\df+ worker.*
SELECT application_name, state, wait_event_type, count(*) FROM pg_stat_activity
WHERE datname=current_database() GROUP BY 1,2,3;
SELECT deadlocks, xact_commit, xact_rollback, temp_bytes FROM pg_stat_database WHERE datname=current_database();
SELECT event, to_state, count(*) FROM app.approval_event GROUP BY 1,2;
SELECT version, from_state, event, to_version, to_state FROM workflow.transition
WHERE workflow='approval' ORDER BY string_to_array(version,'.')::int[], from_state, event;
SELECT version, state, count(*) FROM app.approval GROUP BY 1,2;
SELECT * FROM app.job_kind ORDER BY kind;
SELECT worker.metrics();
SELECT id,kind,item_id,status,attempts,due_at FROM app.job
WHERE status <> 'done' ORDER BY due_at LIMIT 20;
