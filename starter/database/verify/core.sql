BEGIN;
-- Migrations cannot become API roles, so ask for each role's privileges by name.
SELECT 1 / bool_and(has_schema_privilege(r, 'api', 'usage') AND NOT has_schema_privilege(r, 'app', 'usage'))::int
FROM unnest(ARRAY['app_anon','app_member','app_dispatcher']) r;
ROLLBACK;
