-- Every view and command another role can use through the API, one name per line.
SELECT DISTINCT name FROM (
  SELECT p.proname AS name FROM pg_proc p
  CROSS JOIN aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
  WHERE p.pronamespace = 'api'::regnamespace AND a.grantee <> p.proowner
  UNION ALL
  SELECT c.relname FROM pg_class c LEFT JOIN pg_attribute u ON u.attrelid = c.oid AND u.attacl IS NOT NULL
  CROSS JOIN LATERAL (SELECT * FROM aclexplode(c.relacl) UNION ALL SELECT * FROM aclexplode(u.attacl)) a
  WHERE c.relnamespace = 'api'::regnamespace AND c.relkind = 'v'
    AND a.grantee <> c.relowner AND a.privilege_type = 'SELECT'
) api ORDER BY name;
