BEGIN;
SELECT 1 / (NOT EXISTS (
  SELECT FROM app.approval
  WHERE state IS DISTINCT FROM app.approval_machine_state(machine_shard, machine_id)
))::int;
SELECT 1 / (count(*) = 2)::int FROM pg_trigger
WHERE tgenabled = 'O' AND tgname IN ('set_approval_chart', 'sync_approval_state');
ROLLBACK;
