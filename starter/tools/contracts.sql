-- The views in api and the commands a signed-in or anonymous browser user may call.
-- Add your own browser roles to the list below.
SELECT json_build_object(
  'views', (SELECT coalesce(json_object_agg(view, columns ORDER BY view), '{}') FROM (
    SELECT c.relname AS view, json_agg(json_build_array(a.attname,t.typname) ORDER BY a.attnum) AS columns
    FROM pg_class c JOIN pg_attribute a ON a.attrelid = c.oid AND a.attnum > 0 AND NOT a.attisdropped
    JOIN pg_type t ON t.oid = a.atttypid
    WHERE c.relnamespace = 'api'::regnamespace AND c.relkind = 'v'
    GROUP BY c.relname
  ) views),
  'commands', (SELECT coalesce(json_agg(json_build_object(
      'name', p.proname, 'set', p.proretset, 'result', (SELECT typname FROM pg_type WHERE oid = p.prorettype), 'optional', p.pronargdefaults,
      'args', (SELECT coalesce(json_agg(json_build_array(p.proargnames[i], t.typname) ORDER BY i), '[]')
               FROM unnest(p.proargtypes::oid[]) WITH ORDINALITY AS arg(type, i) JOIN pg_type t ON t.oid = arg.type)
    ) ORDER BY p.proname), '[]')
    FROM pg_proc p
    WHERE p.pronamespace = 'api'::regnamespace AND p.prokind = 'f'
      AND EXISTS (SELECT FROM pg_roles r WHERE r.rolname IN ('app_anon', 'app_member')
                  AND has_function_privilege(r.oid, p.oid, 'EXECUTE'))
  )
);
