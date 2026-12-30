-- Every view and command another role can use through the API, one name per line.
SELECT DISTINCT name FROM (
  SELECT p.proname AS name FROM pg_proc p
  CROSS JOIN aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
  WHERE p.pronamespace = 'api'::regnamespace AND a.grantee <> p.proowner
  UNION ALL
  SELECT c.relname FROM pg_class c CROSS JOIN aclexplode(c.relacl) a
  WHERE c.relnamespace = 'api'::regnamespace AND c.relkind = 'v'
    AND a.grantee <> c.relowner AND a.privilege_type = 'SELECT'
) api ORDER BY name;
