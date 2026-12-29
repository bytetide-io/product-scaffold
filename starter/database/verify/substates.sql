BEGIN;
SELECT 1 / (pg_get_functiondef('app.approval_machine_state(bigint,bigint)'::regprocedure) LIKE '%parent_id%')::int;
SELECT 1 / (pg_get_functiondef('app.available_events(bigint,text)'::regprocedure) LIKE '%parent_id%')::int;
SELECT 1 / (pg_get_functiondef('app.transition_approval(uuid,text,uuid)'::regprocedure) LIKE '%done.%')::int;
SELECT 1 / (app.approval_machine_state(machine_shard, machine_id) = state)::int FROM app.approval;
ROLLBACK;
