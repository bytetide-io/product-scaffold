BEGIN;
SELECT 1 / (obj_description('app.approval'::regclass, 'pg_class') IS NOT NULL)::int;
ROLLBACK;
