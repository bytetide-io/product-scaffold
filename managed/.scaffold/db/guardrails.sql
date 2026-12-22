BEGIN;
SELECT plan(6);
SELECT is_empty($$
  SELECT c.oid::regclass FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
  WHERE n.nspname IN ('app', 'ref', 'auth', 'api') AND c.relkind IN ('r','p')
    AND NOT (c.relrowsecurity AND c.relforcerowsecurity)
$$, 'application tables enable and force row-level security');
SELECT is_empty($$
  SELECT c.oid::regclass FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
  WHERE n.nspname = 'api' AND c.relkind IN ('r','p','m','f')
$$, 'API schema contains no tables or materialized views');
SELECT is_empty($$
  SELECT c.oid::regclass FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
  WHERE n.nspname = 'api' AND c.relkind = 'v'
    AND NOT coalesce(c.reloptions @> ARRAY['security_invoker=true'], false)
$$, 'API views run as the caller');
SELECT is_empty($$
  SELECT p.oid::regprocedure FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname IN ('app', 'ref', 'auth', 'api') AND (
    EXISTS (
      SELECT FROM aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
      WHERE a.grantee = 0 AND a.privilege_type = 'EXECUTE'
    ) OR (p.prosecdef AND NOT EXISTS (
      SELECT FROM unnest(p.proconfig) config WHERE config LIKE 'search_path=%'
    ))
  )
$$, 'application functions use explicit grants and privileged functions pin search_path');
-- Inspect effective grants, including PUBLIC, group roles and column grants.
-- Include new client roles as soon as they receive USAGE on api.
CREATE TEMP VIEW api_callers AS
SELECT r.oid, r.rolname, r.rolbypassrls, n.oid AS api_schema, n.nspowner AS api_owner
FROM pg_roles r CROSS JOIN pg_namespace n
WHERE n.nspname = 'api' AND (
  r.rolname IN ('api_authenticator', 'app_anon', 'app_reviewer')
  OR (has_schema_privilege(r.oid, n.oid, 'USAGE')
    AND r.oid <> n.nspowner AND NOT r.rolsuper AND r.rolname !~ '^pg_')
);

SELECT is_empty($$
  SELECT r.rolname FROM pg_temp.api_callers r
  WHERE r.rolbypassrls OR pg_has_role(r.oid, r.api_owner, 'SET')
    OR has_schema_privilege(r.oid, r.api_schema, 'CREATE')
    OR EXISTS (
      SELECT FROM pg_namespace n WHERE n.nspname IN ('app','ref','auth','fsm')
        AND has_schema_privilege(r.oid, n.oid, 'USAGE, CREATE')
    )
$$, 'API callers cannot bypass RLS, create API objects or access private schemas');

SELECT is_empty($$
  SELECT r.rolname, c.oid::regclass
  FROM pg_temp.api_callers r CROSS JOIN pg_class c
  JOIN pg_namespace n ON n.oid = c.relnamespace
  WHERE n.nspname IN ('app','ref','auth','fsm','api') AND c.relkind IN ('r','p','v','f')
    AND (has_any_column_privilege(r.oid, c.oid, 'INSERT, UPDATE')
      OR has_table_privilege(r.oid, c.oid, 'DELETE, TRUNCATE, TRIGGER'))
$$, 'API callers write only through commands. Revoke table, column and view write grants');
SELECT * FROM finish();
ROLLBACK;
