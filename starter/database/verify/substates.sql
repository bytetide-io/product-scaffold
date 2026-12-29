BEGIN;
SELECT 1 / (pg_get_functiondef('app.approval_machine_state(bigint,bigint)'::regprocedure) LIKE '%parent_id%')::int;
SELECT 1 / (pg_get_functiondef('app.available_events(bigint,text)'::regprocedure) LIKE '%parent_id%')::int;
SELECT 1 / count(*) FROM pg_constraint WHERE conrelid = 'app.approval_receipt'::regclass AND conname = 'receipt_event_from_caller';
SELECT 1 / (pg_get_triggerdef(oid) NOT LIKE '%NEW.event%' AND pg_get_triggerdef(oid) LIKE '%result_state%')::int
FROM pg_trigger WHERE tgrelid = 'app.approval_receipt'::regclass AND tgname = 'approval_delivery';
SELECT 1 / (app.approval_machine_state(machine_shard, machine_id) = state)::int FROM app.approval;
ROLLBACK;
