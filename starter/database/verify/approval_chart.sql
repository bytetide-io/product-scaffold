BEGIN;
SELECT 1 / (count(*) = 3)::int FROM pg_constraint
WHERE convalidated AND contype = 'f' AND (
  (conrelid = 'app.approval'::regclass AND conname = 'approval_machine_fk' AND cardinality(conkey) = 3)
  OR (conrelid = 'app.approval'::regclass AND conname = 'approval_chart_fk')
  OR (conrelid = 'fsm.state_machine_state'::regclass AND conname = 'machine_state_chart_fk')
);
SELECT 1 / (EXISTS (SELECT FROM pg_trigger WHERE tgrelid = 'app.approval'::regclass
  AND tgname = 'set_approval_chart' AND tgenabled = 'O'))::int;
ROLLBACK;
