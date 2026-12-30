-- Print who can reach what, one permission per line in a stable order.
-- Products commit the output, so CI and reviewers see every change to it.
SET search_path = pg_catalog;
WITH namespaces AS (
  SELECT oid, nspname, nspowner, nspacl FROM pg_namespace
  WHERE nspname !~ '^pg_' AND nspname NOT IN ('information_schema','sqitch')
), extension_objects AS (
  SELECT classid, objid FROM pg_depend WHERE deptype = 'e'
), relations AS (
  SELECT c.*, substring(obj_description(c.oid, 'pg_class') FROM 'Owner rights reviewed: .*') AS review,
    format('%I.%I', n.nspname, c.relname) AS label
  FROM pg_class c JOIN namespaces n ON n.oid = c.relnamespace
  WHERE c.relkind IN ('r','p','v','m','f')
    AND NOT EXISTS (SELECT FROM extension_objects e WHERE e.classid = 'pg_class'::regclass AND e.objid = c.oid)
), functions AS (
  SELECT p.*, substring(obj_description(p.oid, 'pg_proc') FROM 'Owner rights reviewed: .*') AS review,
    format('%I.%I(%s)', n.nspname, p.proname, pg_get_function_identity_arguments(p.oid)) AS label
  FROM pg_proc p JOIN namespaces n ON n.oid = p.pronamespace
  WHERE n.nspname <> 'fsm'
    AND NOT EXISTS (SELECT FROM extension_objects e WHERE e.classid = 'pg_proc'::regclass AND e.objid = p.oid)
), role_names AS (
  SELECT oid, rolname::text AS name FROM pg_roles UNION ALL SELECT 0, 'PUBLIC'
), lines AS (
  SELECT 'database: owner ' || pg_get_userbyid(datdba) AS line
  FROM pg_database WHERE datname = current_database()
  UNION ALL
  SELECT 'role ' || r.rolname || concat(CASE WHEN r.rolcanlogin THEN ' login' END,
      CASE WHEN r.rolsuper THEN ' superuser' END, CASE WHEN r.rolbypassrls THEN ' bypassrls' END)
  FROM pg_roles r WHERE r.rolname !~ '^pg_' AND r.rolname <> current_user
  UNION ALL
  SELECT format('member %s can become %s', m.rolname, r.rolname)
  FROM pg_auth_members a JOIN pg_roles m ON m.oid = a.member JOIN pg_roles r ON r.oid = a.roleid
  WHERE m.rolname !~ '^pg_'
  UNION ALL
  SELECT format('schema %I: %s to %s', n.nspname, string_agg(a.privilege_type, ', ' ORDER BY a.privilege_type), g.name)
  FROM namespaces n CROSS JOIN aclexplode(coalesce(n.nspacl, acldefault('n', n.nspowner))) a
  JOIN role_names g ON g.oid = a.grantee
  WHERE a.grantee <> n.nspowner GROUP BY n.nspname, g.name
  UNION ALL
  SELECT format('relation %s: owner %s%s%s', c.label, pg_get_userbyid(c.relowner),
    CASE WHEN c.relkind IN ('r','p') THEN CASE WHEN c.relrowsecurity AND c.relforcerowsecurity THEN ', RLS forced'
      WHEN c.relrowsecurity THEN ', RLS not forced' ELSE ', no RLS' END
      WHEN c.reloptions @> ARRAY['security_invoker=true'] THEN ', runs as caller' ELSE ', runs as owner' END,
    '. ' || regexp_replace(c.review, '\s+', ' ', 'g'))
  FROM relations c
  UNION ALL
  SELECT format('relation %s: %s to %s', c.label, string_agg(a.privilege_type, ', ' ORDER BY a.privilege_type), g.name)
  FROM relations c CROSS JOIN aclexplode(c.relacl) a JOIN role_names g ON g.oid = a.grantee
  WHERE a.grantee <> c.relowner GROUP BY c.label, g.name
  UNION ALL
  SELECT format('relation %s: %s (%s) to %s', c.label, a.privilege_type,
    string_agg(quote_ident(t.attname), ', ' ORDER BY t.attname), g.name)
  FROM relations c JOIN pg_attribute t ON t.attrelid = c.oid AND NOT t.attisdropped
  CROSS JOIN aclexplode(t.attacl) a JOIN role_names g ON g.oid = a.grantee
  GROUP BY c.label, a.privilege_type, g.name
  UNION ALL
  SELECT format('policy %s %I: %s %s to %s%s%s', c.label, p.polname,
    CASE WHEN p.polpermissive THEN 'allow' ELSE 'restrict' END,
    CASE p.polcmd WHEN 'r' THEN 'SELECT' WHEN 'a' THEN 'INSERT' WHEN 'w' THEN 'UPDATE' WHEN 'd' THEN 'DELETE' ELSE 'ALL' END,
    (SELECT string_agg(g.name, ', ' ORDER BY g.name) FROM role_names g WHERE g.oid = ANY (p.polroles)),
    ' using ' || regexp_replace(pg_get_expr(p.polqual, p.polrelid), '\s+', ' ', 'g'),
    ' check ' || regexp_replace(pg_get_expr(p.polwithcheck, p.polrelid), '\s+', ' ', 'g'))
  FROM pg_policy p JOIN relations c ON c.oid = p.polrelid
  WHERE c.label !~ '^fsm\.'
  UNION ALL
  SELECT format('function %s: runs as %s, callable by %s%s', p.label,
    CASE WHEN p.prosecdef THEN pg_get_userbyid(p.proowner)::text ELSE 'caller' END,
    coalesce((SELECT string_agg(g.name, ', ' ORDER BY g.name)
      FROM aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a JOIN role_names g ON g.oid = a.grantee
      WHERE a.privilege_type = 'EXECUTE' AND a.grantee <> p.proowner), 'owner only'),
    '. ' || regexp_replace(p.review, '\s+', ' ', 'g'))
  FROM functions p
)
SELECT line FROM lines ORDER BY line COLLATE "C";
