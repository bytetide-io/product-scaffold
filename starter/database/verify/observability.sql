BEGIN;
SELECT 1 / has_schema_privilege('app_observer', 'observability', 'usage')::int;
SELECT 1 / (count(*) = 8 AND bool_and(has_table_privilege('app_observer', oid, 'select')))::int
FROM pg_class WHERE relnamespace = 'observability'::regnamespace AND relkind = 'v';
SELECT * FROM observability.state_durations LIMIT 1;
ROLLBACK;
