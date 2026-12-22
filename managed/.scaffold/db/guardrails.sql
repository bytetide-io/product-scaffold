BEGIN;
SELECT plan(4);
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
  WHERE n.nspname IN ('app', 'api') AND (
    EXISTS (
      SELECT FROM aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
      WHERE a.grantee = 0 AND a.privilege_type = 'EXECUTE'
    ) OR (p.prosecdef AND NOT EXISTS (
      SELECT FROM unnest(p.proconfig) config WHERE config LIKE 'search_path=%'
    ))
  )
$$, 'application functions use explicit grants and privileged functions pin search_path');
SELECT * FROM finish();
ROLLBACK;
