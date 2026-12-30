BEGIN;
SELECT plan(9);

-- Discover product schemas at test time. Sqitch owns its registry and the
-- statechart engine has its own table policies. Still check API access to both.
CREATE TEMP VIEW product_schemas AS
SELECT oid, nspname FROM pg_namespace
WHERE nspname !~ '^pg_' AND nspname <> 'information_schema';

-- public can contain product objects alongside pgTAP and other extensions.
CREATE TEMP VIEW product_relations AS
SELECT c.oid, c.relkind, c.relrowsecurity, c.relforcerowsecurity, n.nspname
FROM pg_class c JOIN product_schemas n ON n.oid = c.relnamespace
WHERE c.relkind IN ('r','p','v','f') AND NOT EXISTS (
  SELECT FROM pg_depend d WHERE d.classid = 'pg_class'::regclass
    AND d.objid = c.oid AND d.deptype = 'e'
);

SELECT is_empty($$
  SELECT oid::regclass FROM pg_temp.product_relations
  WHERE nspname NOT IN ('fsm','sqitch') AND relkind IN ('r','p')
    AND NOT (relrowsecurity AND relforcerowsecurity)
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
  SELECT p.oid::regprocedure FROM pg_proc p JOIN pg_temp.product_schemas n ON n.oid = p.pronamespace
  WHERE n.nspname NOT IN ('fsm','sqitch') AND NOT EXISTS (
    SELECT FROM pg_depend d WHERE d.classid = 'pg_proc'::regclass
      AND d.objid = p.oid AND d.deptype = 'e'
  ) AND (
    EXISTS (
      SELECT FROM aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
      WHERE a.grantee = 0 AND a.privilege_type = 'EXECUTE'
    ) OR (p.prosecdef AND NOT EXISTS (
      SELECT FROM unnest(p.proconfig) config WHERE config LIKE 'search_path=%'
    ))
  )
$$, 'application functions use explicit grants and privileged functions pin search_path');
-- Inspect effective grants, including PUBLIC, group roles and column grants.
-- Include new client roles as soon as they receive USAGE on api. The database
-- owner runs migrations and reaches everything by design, so it is no caller.
-- Any other role that can become it is one, because products name PostgREST's
-- login differently. Migrations sign in as the owner itself.
CREATE TEMP VIEW api_callers AS
SELECT r.oid, r.rolname, r.rolbypassrls, n.oid AS api_schema, n.nspowner AS api_owner,
  d.datdba AS database_owner
FROM pg_roles r CROSS JOIN pg_namespace n
JOIN pg_database d ON d.datname = current_database()
WHERE n.nspname = 'api' AND (
  r.rolname IN ('api_authenticator', 'app_anon', 'app_reviewer')
  OR (r.oid NOT IN (n.nspowner, d.datdba) AND NOT r.rolsuper AND r.rolname !~ '^pg_'
    AND (has_schema_privilege(r.oid, n.oid, 'USAGE') OR pg_has_role(r.oid, d.datdba, 'MEMBER')))
);

SELECT is_empty($$
  SELECT r.rolname FROM pg_temp.api_callers r
  WHERE r.rolbypassrls OR pg_has_role(r.oid, r.api_owner, 'SET')
    OR pg_has_role(r.oid, r.database_owner, 'MEMBER')
    OR has_schema_privilege(r.oid, r.api_schema, 'CREATE')
    OR has_schema_privilege(r.oid, 'public', 'CREATE')
    OR EXISTS (
      SELECT FROM pg_temp.product_schemas n WHERE n.nspname NOT IN ('api','public')
        AND has_schema_privilege(r.oid, n.oid, 'USAGE, CREATE')
    )
$$, 'API callers cannot bypass RLS, become the database owner, create API objects or access private schemas');

SELECT is_empty($$
  SELECT r.rolname, c.oid::regclass
  FROM pg_temp.api_callers r CROSS JOIN pg_temp.product_relations c
  WHERE has_any_column_privilege(r.oid, c.oid, 'INSERT, UPDATE')
     OR has_table_privilege(r.oid, c.oid, 'DELETE, TRUNCATE, TRIGGER')
$$, 'API callers write only through commands. Revoke table, column and view write grants');

-- A SECURITY DEFINER command has the powers of its owner. Table owners usually
-- have a policy for every row, so a command without a check would expose them all.
-- A migration that forgets SET ROLE leaves its function with the database owner,
-- which can become every application role.
SELECT is_empty($$
  SELECT p.oid::regprocedure, o.rolname
  FROM pg_proc p JOIN pg_temp.product_schemas n ON n.oid = p.pronamespace
  JOIN pg_roles o ON o.oid = p.proowner
  WHERE p.prosecdef AND n.nspname NOT IN ('fsm','sqitch') AND NOT EXISTS (
    SELECT FROM pg_depend d WHERE d.classid = 'pg_proc'::regclass
      AND d.objid = p.oid AND d.deptype = 'e'
  ) AND (
    o.rolsuper OR o.rolbypassrls
    OR pg_has_role(o.oid, (SELECT datdba FROM pg_database WHERE datname = current_database()), 'MEMBER')
    OR n.nspname = 'api' AND (
      EXISTS (
        SELECT FROM pg_class c JOIN pg_temp.product_schemas s ON s.oid = c.relnamespace
        WHERE c.relkind IN ('r','p') AND pg_has_role(o.oid, c.relowner, 'MEMBER')
      ) OR EXISTS (
        SELECT FROM pg_temp.product_schemas s
        WHERE s.nspname = 'fsm' AND has_schema_privilege(o.oid, s.oid, 'USAGE')
      )
    )
  )
$$, 'privileged functions run as roles limited by row-level security, never as the migration role');

-- The check above covers functions in api. A command can also reach every row by
-- calling a private function, reading a private view, or writing to a table with a
-- trigger, that runs as a table owner. A trigger needs no EXECUTE grant.
-- Some of those are needed, so a person reviews each one and records why in its
-- comment. make access prints the reason, so a new one shows up in the PR.
SELECT is_empty($$
  SELECT p.oid::regprocedure::text, o.rolname
  FROM pg_proc p JOIN pg_temp.product_schemas n ON n.oid = p.pronamespace
  JOIN pg_roles o ON o.oid = p.proowner
  WHERE p.prosecdef AND n.nspname NOT IN ('fsm','sqitch') AND NOT EXISTS (
    SELECT FROM pg_depend d WHERE d.classid = 'pg_proc'::regclass
      AND d.objid = p.oid AND d.deptype = 'e'
  ) AND EXISTS (
    SELECT FROM pg_class c JOIN pg_temp.product_schemas s ON s.oid = c.relnamespace
    WHERE c.relkind IN ('r','p') AND pg_has_role(o.oid, c.relowner, 'MEMBER')
  ) AND (EXISTS (
    SELECT FROM aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
    WHERE a.grantee <> p.proowner AND a.privilege_type = 'EXECUTE'
  ) OR EXISTS (
    SELECT FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid
    LEFT JOIN pg_attribute u ON u.attrelid = c.oid AND u.attacl IS NOT NULL
    CROSS JOIN LATERAL (SELECT * FROM aclexplode(c.relacl) UNION ALL SELECT * FROM aclexplode(u.attacl)) a
    WHERE t.tgfoid = p.oid AND a.grantee <> c.relowner
      AND a.privilege_type IN ('INSERT','UPDATE','DELETE','TRUNCATE')
  )) AND coalesce(obj_description(p.oid, 'pg_proc'), '') !~ 'Owner rights reviewed: \S'
  UNION ALL
  SELECT c.oid::regclass::text, o.rolname
  FROM pg_class c JOIN pg_temp.product_schemas n ON n.oid = c.relnamespace
  JOIN pg_roles o ON o.oid = c.relowner
  WHERE c.relkind IN ('v','m') AND n.nspname NOT IN ('fsm','sqitch')
    AND NOT coalesce(c.reloptions @> ARRAY['security_invoker=true'], false)
    AND NOT EXISTS (
      SELECT FROM pg_depend d WHERE d.classid = 'pg_class'::regclass
        AND d.objid = c.oid AND d.deptype = 'e'
    ) AND EXISTS (
      SELECT FROM pg_class t JOIN pg_temp.product_schemas s ON s.oid = t.relnamespace
      WHERE t.relkind IN ('r','p') AND pg_has_role(o.oid, t.relowner, 'MEMBER')
    ) AND EXISTS (
      SELECT FROM (
        SELECT oid FROM pg_temp.api_callers
        UNION SELECT f.proowner FROM pg_proc f
        WHERE f.pronamespace = 'api'::regnamespace AND f.prosecdef
      ) reader WHERE reader.oid <> c.relowner AND (
        has_any_column_privilege(reader.oid, c.oid, 'SELECT, INSERT, UPDATE')
        OR has_table_privilege(reader.oid, c.oid, 'DELETE'))
    ) AND coalesce(obj_description(c.oid, 'pg_class'), '') !~ 'Owner rights reviewed: \S'
$$, 'functions and views with a table owner''s rights check access themselves and say so in a comment starting "Owner rights reviewed:"');

-- PostgREST applies the settings of the role it switches to, never those of the
-- roles that one inherits from. Migrations sign in as the database owner. Without
-- a lock limit, one that waits for a slow read makes every later request wait too.
SELECT is_empty($$
  SELECT r.rolname, setting
  FROM pg_roles r CROSS JOIN unnest(ARRAY['statement_timeout','lock_timeout']) setting
  WHERE (
    (NOT r.rolcanlogin AND r.oid IN (SELECT oid FROM pg_temp.api_callers c
      WHERE has_schema_privilege(c.oid, c.api_schema, 'USAGE')))
    OR (setting = 'lock_timeout' AND r.rolcanlogin AND NOT r.rolsuper
      AND r.oid = (SELECT datdba FROM pg_database WHERE datname = current_database()))
  ) AND NOT EXISTS (
    SELECT FROM unnest(r.rolconfig) config WHERE config ~ ('^' || setting || '=.*[1-9]')
  )
$$, 'API roles limit how long a statement runs and waits, and migrations limit how long they wait. Use ALTER ROLE ... SET');
SELECT * FROM finish();
ROLLBACK;
