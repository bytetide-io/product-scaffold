BEGIN;
SELECT 1 / (pg_get_expr(polqual, polrelid) LIKE '%ANY (ARRAY(%')::int FROM pg_policy
WHERE polrelid = 'app.approval'::regclass AND polname = 'approval_assigned';
SELECT 1 / (obj_description('app.transition_approval(uuid,text,uuid)'::regprocedure, 'pg_proc')
  LIKE '%Owner rights reviewed: %')::int;
ROLLBACK;
