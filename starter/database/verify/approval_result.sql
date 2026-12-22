BEGIN;
SELECT result_state FROM app.approval_receipt WHERE false;
SELECT 1 / (count(*) = 2)::int FROM pg_constraint
WHERE conrelid = 'app.approval'::regclass AND convalidated
  AND conname IN ('approval_machine_unique', 'approval_machine_fk');
SET LOCAL ROLE app_owner;
SELECT app.approval_machine_state(machine_shard, machine_id) FROM app.approval LIMIT 1;
ROLLBACK;
