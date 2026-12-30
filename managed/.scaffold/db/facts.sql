-- Describes everything a product's schema files define, one JSON object per fact, so two
-- databases can be compared. Column order is left out, because ALTER TABLE cannot choose it.
SET search_path = pg_catalog;
WITH extension_member AS (
  SELECT classid, objid FROM pg_depend WHERE deptype = 'e'
), n AS (
  SELECT oid, nspname, nspowner, nspacl FROM pg_namespace
  WHERE nspname !~ '^pg_' AND nspname NOT IN ('information_schema','sqitch')
), rel AS (
  SELECT c.*, format('%I.%I', n.nspname, c.relname) AS name FROM pg_class c JOIN n ON n.oid = c.relnamespace
  WHERE ('pg_class'::regclass, c.oid) NOT IN (SELECT classid, objid FROM extension_member) AND c.relkind <> 't'
    AND ('pg_type'::regclass, c.reltype) NOT IN (SELECT classid, objid FROM extension_member)
), fn AS (
  SELECT p.*, p.oid::regprocedure::text AS name FROM pg_proc p JOIN n ON n.oid = p.pronamespace
  WHERE ('pg_proc'::regclass, p.oid) NOT IN (SELECT classid, objid FROM extension_member)
), typ AS (
  SELECT t.*, format('%I.%I', n.nspname, t.typname) AS name FROM pg_type t JOIN n ON n.oid = t.typnamespace
  LEFT JOIN pg_class c ON c.oid = t.typrelid
  WHERE ('pg_type'::regclass, t.oid) NOT IN (SELECT classid, objid FROM extension_member)
    AND (t.typtype IN ('d','e','r') OR c.relkind = 'c')
), fact(kind, object, part, value) AS (
  SELECT 'extension', extname::text, 'installed', 'true' FROM pg_extension WHERE extname NOT IN ('plpgsql','pgtap')
  UNION ALL SELECT 'schema', nspname::text, v.* FROM n, LATERAL (VALUES
    ('owner', CASE WHEN nspname <> 'public' THEN pg_get_userbyid(nspowner)::text END),
    ('comment', obj_description(oid, 'pg_namespace')),
    ('grants', (SELECT string_agg(a::text, ', ' ORDER BY a::text) FROM unnest(nspacl) a))) v
  UNION ALL SELECT 'relation', name, v.* FROM rel, LATERAL (VALUES
    ('kind', CASE relkind WHEN 'r' THEN 'table' WHEN 'v' THEN 'view' WHEN 'm' THEN 'materialized view'
      WHEN 'i' THEN 'index' WHEN 'S' THEN 'sequence' ELSE relkind::text END),
    ('owner', pg_get_userbyid(relowner)::text),
    ('row-level security', CASE WHEN relkind IN ('r','p') THEN
      concat_ws(' and ', CASE WHEN relrowsecurity THEN 'enabled' END, CASE WHEN relforcerowsecurity THEN 'forced' END) END),
    ('options', array_to_string(reloptions, ', ')),
    ('comment', obj_description(oid, 'pg_class')),
    ('definition', CASE WHEN relkind IN ('v','m') THEN pg_get_viewdef(oid)
      WHEN relkind IN ('i','I') THEN pg_get_indexdef(oid)
      WHEN relkind = 'S' THEN (SELECT format('%s start %s by %s min %s max %s cache %s cycle %s',
        seqtypid::regtype, seqstart, seqincrement, seqmin, seqmax, seqcache, seqcycle) FROM pg_sequence WHERE seqrelid = rel.oid)
      ELSE nullif(concat_ws(' ', pg_get_partkeydef(oid), pg_get_expr(relpartbound, oid)), '') END),
    ('grants', CASE WHEN relkind NOT IN ('i','I') THEN (SELECT string_agg(a::text, ', ' ORDER BY a::text)
      FROM unnest(coalesce(relacl, acldefault(CASE relkind WHEN 'S' THEN 's' ELSE 'r' END::"char", relowner))) a) END)) v
  UNION ALL SELECT 'column', rel.name || '.' || quote_ident(attname), v.* FROM rel JOIN pg_attribute a ON attrelid = rel.oid
    LEFT JOIN pg_attrdef d ON d.adrelid = attrelid AND d.adnum = attnum,
    LATERAL (VALUES
      ('type', format_type(atttypid, atttypmod) || CASE WHEN attnotnull THEN ' NOT NULL' ELSE '' END),
      ('value', nullif(concat_ws(' ', nullif(attidentity::text, ''), nullif(attgenerated::text, ''), pg_get_expr(adbin, adrelid)), '')),
      ('collation', (SELECT collname::text FROM pg_collation c, pg_type t WHERE c.oid = attcollation AND t.oid = atttypid AND attcollation <> typcollation)),
      ('comment', col_description(attrelid, attnum)),
      ('grants', (SELECT string_agg(x::text, ', ' ORDER BY x::text) FROM unnest(attacl) x))) v
    WHERE attnum > 0 AND NOT attisdropped AND relkind NOT IN ('i','I','S')
  UNION ALL SELECT 'constraint', format('%s %I', coalesce(rel.name, contypid::regtype::text), conname), 'definition', pg_get_constraintdef(c.oid)
    FROM pg_constraint c JOIN n ON n.oid = connamespace LEFT JOIN rel ON rel.oid = conrelid
    WHERE contype NOT IN ('n','t') -- NOT NULL is part of the column, and triggers follow below.
  UNION ALL SELECT 'policy', format('%s %I', rel.name, polname), 'definition', concat_ws(' ',
      CASE WHEN polpermissive THEN 'permissive' ELSE 'restrictive' END, 'command', polcmd,
      'to', (SELECT string_agg(CASE r WHEN 0 THEN 'public' ELSE pg_get_userbyid(r) END, ', ' ORDER BY r) FROM unnest(polroles) r),
      'using (' || pg_get_expr(polqual, polrelid) || ')', 'with check (' || pg_get_expr(polwithcheck, polrelid) || ')')
    FROM pg_policy JOIN rel ON rel.oid = polrelid
  UNION ALL SELECT 'trigger', format('%s %I', rel.name, tgname), v.* FROM pg_trigger t JOIN rel ON rel.oid = tgrelid,
    LATERAL (VALUES ('definition', pg_get_triggerdef(t.oid)), ('enabled', tgenabled::text)) v WHERE NOT tgisinternal
  UNION ALL SELECT 'function', name, v.* FROM fn, LATERAL (VALUES
    ('owner', pg_get_userbyid(proowner)::text),
    ('comment', obj_description(oid, 'pg_proc')),
    ('definition', CASE WHEN prokind <> 'a' THEN pg_get_functiondef(oid) ELSE (SELECT row(a.*)::text FROM pg_aggregate a WHERE aggfnoid = fn.oid) END),
    ('grants', (SELECT string_agg(a::text, ', ' ORDER BY a::text) FROM unnest(coalesce(proacl, acldefault('f', proowner))) a))) v
  UNION ALL SELECT 'type', name, v.* FROM typ, LATERAL (VALUES
    ('owner', pg_get_userbyid(typowner)::text),
    ('comment', obj_description(oid, 'pg_type')),
    ('definition', CASE typtype WHEN 'e' THEN (SELECT string_agg(enumlabel, ', ' ORDER BY enumsortorder) FROM pg_enum WHERE enumtypid = typ.oid)
      WHEN 'd' THEN concat_ws(' ', format_type(typbasetype, typtypmod), CASE WHEN typnotnull THEN 'NOT NULL' END, 'default ' || typdefault)
      WHEN 'r' THEN (SELECT rngsubtype::regtype::text FROM pg_range WHERE rngtypid = typ.oid) ELSE 'composite' END),
    ('grants', (SELECT string_agg(a::text, ', ' ORDER BY a::text) FROM unnest(coalesce(typacl, acldefault('T', typowner))) a))) v
  UNION ALL SELECT 'default privileges', concat_ws(' ', pg_get_userbyid(defaclrole), 'in ' || n.nspname, defaclobjtype), 'grants',
    (SELECT string_agg(a::text, ', ' ORDER BY a::text) FROM unnest(defaclacl) a)
    FROM pg_default_acl LEFT JOIN pg_namespace n ON n.oid = defaclnamespace
)
SELECT json_build_object('kind', kind, 'object', object, 'part', part, 'value', value)
FROM fact WHERE value <> '' ORDER BY kind, object, part;
