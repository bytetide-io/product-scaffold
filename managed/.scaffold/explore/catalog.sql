-- One JSON document describing the deployed database: structure, access and
-- statecharts. It holds definitions and counts, never the contents of a row.
BEGIN READ ONLY;
SET LOCAL search_path = pg_catalog;
SET LOCAL statement_timeout = '15s';
-- Products keep their charts in the workflow schema. Older ones use pg_statecharts.
SELECT to_regclass('workflow.chart') IS NOT NULL AS has_workflow, to_regclass('fsm.statechart') IS NOT NULL AS has_fsm,
  '[]' AS workflow_charts, '[]' AS fsm_charts \gset
\if :has_workflow
WITH item_tables AS (
  SELECT DISTINCT conrelid AS oid FROM pg_constraint
  WHERE contype = 'f' AND confrelid = 'workflow.state'::regclass AND conrelid::regclass::text !~ '^workflow\.'
), counts AS (
  SELECT x.* FROM item_tables t CROSS JOIN LATERAL xmltable('/table/row' PASSING query_to_xml(
    format('SELECT workflow, version, state, count(*) AS items FROM %s GROUP BY 1, 2, 3', t.oid::regclass), false, false, '')
    COLUMNS workflow text, version text, state text, items bigint) x
)
SELECT coalesce(jsonb_agg(jsonb_build_object(
    'name', c.workflow, 'version', c.version, 'deployed', true,
    'states', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', s.state, 'active', s.active, 'parent', NULL,
        'initial', s.is_start, 'final', s.is_final, 'items', coalesce((SELECT sum(n.items) FROM counts n
          WHERE (n.workflow, n.version, n.state) = (s.workflow, s.version, s.state)), 0)
      ) ORDER BY s.is_start DESC, s.is_final, s.state), '[]')
      FROM workflow.state s WHERE (s.workflow, s.version) = (c.workflow, c.version)),
    'transitions', (SELECT coalesce(jsonb_agg(jsonb_build_object('from', t.from_state, 'event', t.event, 'to', t.to_state)
      ORDER BY t.from_state, t.event), '[]')
      FROM workflow.transition t WHERE (t.workflow, t.version) = (c.workflow, c.version) AND t.to_version = t.version),
    'upgrades', (SELECT coalesce(jsonb_agg(jsonb_build_object('from', t.from_state, 'version', t.to_version, 'to', t.to_state)
      ORDER BY t.from_state, t.event), '[]')
      FROM workflow.transition t WHERE (t.workflow, t.version) = (c.workflow, c.version) AND t.to_version <> t.version)
  ) ORDER BY c.workflow, string_to_array(c.version, '.')::int[]), '[]') AS workflow_charts
FROM workflow.chart c \gset
\endif
\if :has_fsm
WITH charts AS (
  SELECT c.id, c.name, array_to_string(c.version::integer[], '.') AS version FROM fsm.statechart c
), current_states AS (
  SELECT statechart_id, state_id, count(*) AS items FROM fsm.state_machine_state
  WHERE exited_at IS NULL GROUP BY statechart_id, state_id
)
SELECT coalesce(jsonb_agg(jsonb_build_object(
      'name', c.name, 'version', c.version, 'deployed', true,
      'states', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'parent', s.parent_id, 'initial', s.is_initial, 'final', s.is_final,
          'items', coalesce((SELECT items FROM current_states n WHERE n.statechart_id = c.id AND n.state_id = s.id), 0)
        ) ORDER BY s.is_initial DESC, s.is_final, s.id), '[]') FROM fsm.state s WHERE s.statechart_id = c.id),
      'transitions', (SELECT coalesce(jsonb_agg(jsonb_build_object('from', t.source_state, 'event', t.event, 'to', t.target_state)
        ORDER BY t.source_state, t.event), '[]') FROM fsm.transition t WHERE t.statechart_id = c.id)
    ) ORDER BY c.name, string_to_array(c.version, '.')::integer[]), '[]') AS fsm_charts FROM charts c \gset
\endif
WITH namespaces AS (
  SELECT oid, nspname FROM pg_namespace
  WHERE nspname !~ '^pg_' AND nspname NOT IN ('information_schema','sqitch')
), extension_objects AS (
  SELECT classid, objid FROM pg_depend WHERE deptype = 'e'
), role_names AS (
  SELECT oid, rolname::text AS name FROM pg_roles UNION ALL SELECT 0, 'PUBLIC'
), relations AS (
  SELECT c.*, n.nspname, format('%I.%I', n.nspname, c.relname) AS label
  FROM pg_class c JOIN namespaces n ON n.oid = c.relnamespace
  WHERE c.relkind IN ('r','p','v','m','f') AND NOT c.relispartition
    AND NOT EXISTS (SELECT FROM extension_objects e WHERE e.classid = 'pg_class'::regclass AND e.objid = c.oid)
), functions AS (
  SELECT p.*, n.nspname, format('%I.%I', n.nspname, p.proname) AS qualified,
         format('%I.%I(%s)', n.nspname, p.proname, pg_get_function_identity_arguments(p.oid)) AS label
  FROM pg_proc p JOIN namespaces n ON n.oid = p.pronamespace
  WHERE n.nspname <> 'fsm' AND p.prokind IN ('f','p')
    AND NOT EXISTS (SELECT FROM extension_objects e WHERE e.classid = 'pg_proc'::regclass AND e.objid = p.oid)
), relation_grants AS (
  SELECT c.oid, g.name AS role, a.privilege_type AS privilege, NULL::jsonb AS columns
  FROM relations c CROSS JOIN aclexplode(c.relacl) a JOIN role_names g ON g.oid = a.grantee
  WHERE a.grantee <> c.relowner
  UNION ALL
  SELECT c.oid, g.name, a.privilege_type, jsonb_agg(t.attname ORDER BY t.attnum)
  FROM relations c JOIN pg_attribute t ON t.attrelid = c.oid AND NOT t.attisdropped
  CROSS JOIN aclexplode(t.attacl) a JOIN role_names g ON g.oid = a.grantee
  GROUP BY c.oid, g.name, a.privilege_type
), columns AS (
  SELECT a.attrelid, jsonb_agg(jsonb_build_object(
      'name', a.attname, 'type', format_type(a.atttypid, a.atttypmod),
      'required', a.attnotnull,
      'key', EXISTS (SELECT FROM pg_index i WHERE i.indrelid = a.attrelid AND i.indisprimary AND a.attnum = ANY (i.indkey)),
      'generated', a.attgenerated <> '',
      'default', pg_get_expr(d.adbin, d.adrelid),
      'description', col_description(a.attrelid, a.attnum)
    ) ORDER BY a.attnum) AS items
  FROM relations c JOIN pg_attribute a ON a.attrelid = c.oid AND a.attnum > 0 AND NOT a.attisdropped
  LEFT JOIN pg_attrdef d ON d.adrelid = a.attrelid AND d.adnum = a.attnum
  GROUP BY a.attrelid
), policies AS (
  SELECT p.polrelid, jsonb_agg(jsonb_build_object(
      'name', p.polname,
      'effect', CASE WHEN p.polpermissive THEN 'allow' ELSE 'restrict' END,
      'command', CASE p.polcmd WHEN 'r' THEN 'SELECT' WHEN 'a' THEN 'INSERT' WHEN 'w' THEN 'UPDATE' WHEN 'd' THEN 'DELETE' ELSE 'ALL' END,
      'roles', (SELECT jsonb_agg(g.name ORDER BY g.name) FROM role_names g WHERE g.oid = ANY (p.polroles)),
      'using', pg_get_expr(p.polqual, p.polrelid),
      'check', pg_get_expr(p.polwithcheck, p.polrelid)
    ) ORDER BY p.polname) AS items
  FROM pg_policy p GROUP BY p.polrelid
), triggers AS (
  SELECT t.tgrelid, jsonb_agg(jsonb_build_object(
      'name', t.tgname, 'function', f.label, 'definition', pg_get_triggerdef(t.oid)
    ) ORDER BY t.tgname) AS items
  FROM pg_trigger t JOIN functions f ON f.oid = t.tgfoid
  WHERE NOT t.tgisinternal GROUP BY t.tgrelid
), view_uses AS (
  SELECT r.ev_class, jsonb_agg(DISTINCT target.label) AS items
  FROM pg_rewrite r JOIN pg_depend d ON d.classid = 'pg_rewrite'::regclass AND d.objid = r.oid
  JOIN (SELECT 'pg_class'::regclass AS classid, oid, label FROM relations
        UNION ALL SELECT 'pg_proc'::regclass, oid, label FROM functions) target
    ON (target.classid, target.oid) = (d.refclassid, d.refobjid) AND target.oid <> r.ev_class
  GROUP BY r.ev_class
), function_uses AS (
  -- PostgreSQL records these only for functions written with BEGIN ATOMIC.
  SELECT d.objid, jsonb_agg(DISTINCT target.label) AS items
  FROM pg_depend d JOIN relations target ON target.oid = d.refobjid
  WHERE d.classid = 'pg_proc'::regclass AND d.refclassid = 'pg_class'::regclass AND d.deptype = 'n'
  GROUP BY d.objid
), foreign_keys AS (
  SELECT source.label AS from_label, k.conname, jsonb_build_object(
      'name', k.conname, 'from', source.label, 'to', target.label,
      'columns', (SELECT jsonb_agg(a.attname ORDER BY u.n) FROM unnest(k.conkey) WITH ORDINALITY u(num, n)
                  JOIN pg_attribute a ON a.attrelid = k.conrelid AND a.attnum = u.num),
      'references', (SELECT jsonb_agg(a.attname ORDER BY u.n) FROM unnest(k.confkey) WITH ORDINALITY u(num, n)
                     JOIN pg_attribute a ON a.attrelid = k.confrelid AND a.attnum = u.num)
    ) AS item
  FROM pg_constraint k JOIN relations source ON source.oid = k.conrelid JOIN relations target ON target.oid = k.confrelid
  WHERE k.contype = 'f'
)
SELECT jsonb_build_object(
  'database', current_database(),
  'relations', (SELECT coalesce(jsonb_agg(jsonb_build_object(
      'id', c.label, 'schema', c.nspname, 'name', c.relname,
      'kind', CASE c.relkind WHEN 'v' THEN 'view' WHEN 'm' THEN 'materialized view' WHEN 'f' THEN 'foreign table' ELSE 'table' END,
      'description', obj_description(c.oid, 'pg_class'),
      'owner', pg_get_userbyid(c.relowner),
      'row_security', CASE WHEN c.relkind IN ('r','p') THEN
        CASE WHEN c.relrowsecurity AND c.relforcerowsecurity THEN 'forced' WHEN c.relrowsecurity THEN 'enabled' ELSE 'off' END END,
      'runs_as', CASE WHEN c.relkind = 'v' THEN
        CASE WHEN c.reloptions @> ARRAY['security_invoker=true'] THEN 'caller' ELSE pg_get_userbyid(c.relowner)::text END END,
      'columns', coalesce((SELECT items FROM columns WHERE attrelid = c.oid), '[]'),
      'uses', coalesce((SELECT items FROM view_uses WHERE ev_class = c.oid), '[]'),
      'triggers', coalesce((SELECT items FROM triggers WHERE tgrelid = c.oid), '[]'),
      'policies', coalesce((SELECT items FROM policies WHERE polrelid = c.oid), '[]'),
      'grants', coalesce((SELECT jsonb_agg(jsonb_build_object('role', g.role, 'privilege', g.privilege, 'columns', g.columns)
        ORDER BY g.role, g.privilege) FROM relation_grants g WHERE g.oid = c.oid), '[]'),
      'definition', CASE WHEN c.relkind IN ('v','m') THEN pg_get_viewdef(c.oid, true) END
    ) ORDER BY c.label), '[]') FROM relations c),
  'foreign_keys', (SELECT coalesce(jsonb_agg(item ORDER BY from_label, conname), '[]') FROM foreign_keys),
  'functions', (SELECT coalesce(jsonb_agg(jsonb_build_object(
      'id', f.label, 'qualified', f.qualified, 'schema', f.nspname, 'name', f.proname,
      'returns', pg_get_function_result(f.oid),
      'description', obj_description(f.oid, 'pg_proc'),
      'owner', pg_get_userbyid(f.proowner),
      'runs_as', CASE WHEN f.prosecdef THEN pg_get_userbyid(f.proowner)::text ELSE 'caller' END,
      'callable_by', coalesce((SELECT jsonb_agg(g.name ORDER BY g.name)
        FROM aclexplode(coalesce(f.proacl, acldefault('f', f.proowner))) a JOIN role_names g ON g.oid = a.grantee
        WHERE a.privilege_type = 'EXECUTE' AND a.grantee <> f.proowner), '[]'),
      'uses', coalesce((SELECT items FROM function_uses WHERE objid = f.oid), '[]'),
      'definition', pg_get_functiondef(f.oid)
    ) ORDER BY f.label), '[]') FROM functions f),
  'roles', (SELECT coalesce(jsonb_agg(jsonb_build_object(
      'name', r.rolname, 'login', r.rolcanlogin,
      'schemas', (SELECT coalesce(jsonb_agg(n.nspname ORDER BY n.nspname), '[]') FROM namespaces n
        WHERE has_schema_privilege(r.oid, n.oid, 'USAGE')),
      'can_become', coalesce((SELECT jsonb_agg(b.rolname ORDER BY b.rolname) FROM pg_auth_members m
        JOIN pg_roles b ON b.oid = m.roleid WHERE m.member = r.oid), '[]')
    ) ORDER BY r.rolname), '[]') FROM pg_roles r WHERE r.rolname !~ '^pg_' AND NOT r.rolsuper),
  'charts', :'workflow_charts'::jsonb || :'fsm_charts'::jsonb
);
ROLLBACK;
