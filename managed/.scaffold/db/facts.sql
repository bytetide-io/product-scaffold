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
  SELECT 'extension', extname::text, 'schema', extnamespace::regnamespace::text FROM pg_extension WHERE extname NOT IN ('plpgsql','pgtap')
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
    ('options', to_json(reloptions)::text),
    ('storage', concat_ws(', ', CASE relpersistence WHEN 'u' THEN 'unlogged' END,
      CASE WHEN relispartition OR relkind = 'r' THEN (SELECT 'inherits ' || string_agg(inhparent::regclass::text, ', ' ORDER BY inhseqno)
        FROM pg_inherits WHERE inhrelid = rel.oid) END,
      CASE WHEN relkind IN ('r','p') AND relreplident <> 'd' THEN 'replica identity ' || relreplident::text || coalesce(' ' ||
        (SELECT indexrelid::regclass::text FROM pg_index WHERE indrelid = rel.oid AND indisreplident), '') END,
      CASE WHEN relkind IN ('i','I') THEN (SELECT concat_ws(', ', CASE WHEN NOT indisvalid THEN 'invalid' END,
        CASE WHEN indisclustered THEN 'clustered' END) FROM pg_index WHERE indexrelid = rel.oid) END)),
    ('owned by', CASE WHEN relkind = 'S' THEN (SELECT refobjid::regclass::text || '.' || (SELECT quote_ident(attname) FROM pg_attribute
      WHERE attrelid = refobjid AND attnum = refobjsubid) FROM pg_depend WHERE classid = 'pg_class'::regclass AND objid = rel.oid
      AND refclassid = 'pg_class'::regclass AND deptype IN ('a','i')) END),
    ('foreign options', (SELECT format('%s %s', srvname, to_json(ftoptions)) FROM pg_foreign_table JOIN pg_foreign_server s ON s.oid = ftserver WHERE ftrelid = rel.oid)),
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
      ('settings', nullif(concat_ws(' ', CASE WHEN attstorage <> (SELECT typstorage FROM pg_type WHERE pg_type.oid = atttypid) THEN 'storage ' || attstorage::text END,
        nullif(attcompression::text, ''), 'statistics ' || attstattarget::text, -- PostgreSQL stamps each column with pg_attver, which differs between databases.
        (SELECT string_agg(o, ', ' ORDER BY o) FROM unnest(attoptions) o WHERE o NOT LIKE 'pg\_attver=%')), '')),
      ('grants', (SELECT string_agg(x::text, ', ' ORDER BY x::text) FROM unnest(attacl) x))) v
    WHERE attnum > 0 AND NOT attisdropped AND relkind NOT IN ('i','I','S')
  UNION ALL SELECT 'constraint', format('%s %I', coalesce(rel.name, contypid::regtype::text), conname), v.*
    FROM pg_constraint c JOIN n ON n.oid = connamespace LEFT JOIN rel ON rel.oid = conrelid,
    LATERAL (VALUES ('definition', pg_get_constraintdef(c.oid)), ('comment', obj_description(c.oid, 'pg_constraint')),
      ('enforcement', CASE WHEN contype = 'f' AND EXISTS (SELECT FROM pg_trigger WHERE tgconstraint = c.oid AND tgenabled <> 'O') THEN 'off' END)) v
    -- NOT NULL is part of the column, unless old rows are still unchecked. Triggers follow below.
    WHERE contype <> 't' AND (contype <> 'n' OR NOT convalidated)
      AND (conrelid = 0 OR rel.oid IS NOT NULL)
  UNION ALL SELECT 'policy', format('%s %I', rel.name, polname), v.* FROM pg_policy JOIN rel ON rel.oid = polrelid, LATERAL (VALUES
    ('comment', obj_description(pg_policy.oid, 'pg_policy')), ('definition', concat_ws(' ',
      CASE WHEN polpermissive THEN 'permissive' ELSE 'restrictive' END, 'command', polcmd,
      'to', (SELECT string_agg(CASE r WHEN 0 THEN 'public' ELSE pg_get_userbyid(r) END, ', ' ORDER BY CASE r WHEN 0 THEN 'public' ELSE pg_get_userbyid(r) END) FROM unnest(polroles) r),
      'using (' || pg_get_expr(polqual, polrelid) || ')', 'with check (' || pg_get_expr(polwithcheck, polrelid) || ')'))) v
  UNION ALL SELECT 'rule', format('%s %I', rel.name, rulename), v.* FROM pg_rewrite r JOIN rel ON rel.oid = ev_class,
    LATERAL (VALUES ('definition', pg_get_ruledef(r.oid)), ('enabled', ev_enabled::text)) v WHERE rulename <> '_RETURN'
  UNION ALL SELECT 'statistics', format('%s.%I', n.nspname, stxname), 'definition', pg_get_statisticsobjdef(s.oid)
    FROM pg_statistic_ext s JOIN n ON n.oid = stxnamespace
  UNION ALL SELECT 'trigger', format('%s %I', rel.name, tgname), v.* FROM pg_trigger t JOIN rel ON rel.oid = tgrelid,
    LATERAL (VALUES ('definition', pg_get_triggerdef(t.oid)), ('enabled', tgenabled::text),
      ('comment', obj_description(t.oid, 'pg_trigger'))) v WHERE NOT tgisinternal
  UNION ALL SELECT 'function', name, v.* FROM fn, LATERAL (VALUES
    ('owner', pg_get_userbyid(proowner)::text),
    ('comment', obj_description(oid, 'pg_proc')),
    ('definition', CASE WHEN prokind <> 'a' THEN pg_get_functiondef(oid) ELSE (SELECT row(a.*)::text FROM pg_aggregate a WHERE aggfnoid = fn.oid) END),
    ('grants', (SELECT string_agg(a::text, ', ' ORDER BY a::text) FROM unnest(coalesce(proacl, acldefault('f', proowner))) a))) v
  UNION ALL SELECT 'type', name, v.* FROM typ, LATERAL (VALUES
    ('owner', pg_get_userbyid(typowner)::text),
    ('comment', obj_description(oid, 'pg_type')),
    ('definition', CASE typtype WHEN 'e' THEN (SELECT json_agg(enumlabel ORDER BY enumsortorder)::text FROM pg_enum WHERE enumtypid = typ.oid)
      WHEN 'd' THEN concat_ws(' ', format_type(typbasetype, typtypmod), CASE WHEN typnotnull THEN 'NOT NULL' END,
        'default ' || typdefault, 'collate ' || nullif(typcollation, 0)::regcollation::text)
      WHEN 'r' THEN (SELECT concat_ws(' ', rngsubtype::regtype, 'collate ' || nullif(rngcollation, 0)::regcollation::text,
        'difference ' || nullif(rngsubdiff::oid, 0)::regproc::text) FROM pg_range WHERE rngtypid = typ.oid) ELSE 'composite' END),
    ('grants', (SELECT string_agg(a::text, ', ' ORDER BY a::text) FROM unnest(coalesce(typacl, acldefault('T', typowner))) a))) v
  UNION ALL SELECT 'default privileges', concat_ws(' ', pg_get_userbyid(defaclrole), 'in ' || n.nspname, defaclobjtype), 'grants',
    (SELECT string_agg(a::text, ', ' ORDER BY a::text) FROM unnest(defaclacl) a)
    FROM pg_default_acl LEFT JOIN pg_namespace n ON n.oid = defaclnamespace
  -- Rarely used kinds. Only their presence is compared, so review their details by hand.
  UNION ALL SELECT 'other', i.type || ' ' || i.identity, 'exists', 'true' FROM (
    SELECT 'pg_operator'::regclass AS class, oid, oprnamespace AS space FROM pg_operator
    UNION ALL SELECT 'pg_opclass'::regclass, oid, opcnamespace FROM pg_opclass
    UNION ALL SELECT 'pg_opfamily'::regclass, oid, opfnamespace FROM pg_opfamily
    UNION ALL SELECT 'pg_collation'::regclass, oid, collnamespace FROM pg_collation
    UNION ALL SELECT 'pg_conversion'::regclass, oid, connamespace FROM pg_conversion
    UNION ALL SELECT 'pg_ts_config'::regclass, oid, cfgnamespace FROM pg_ts_config
    UNION ALL SELECT 'pg_ts_dict'::regclass, oid, dictnamespace FROM pg_ts_dict
    UNION ALL SELECT 'pg_ts_parser'::regclass, oid, prsnamespace FROM pg_ts_parser
    UNION ALL SELECT 'pg_ts_template'::regclass, oid, tmplnamespace FROM pg_ts_template
    UNION ALL SELECT 'pg_publication'::regclass, oid, NULL FROM pg_publication
    UNION ALL SELECT 'pg_event_trigger'::regclass, oid, NULL FROM pg_event_trigger
    UNION ALL SELECT 'pg_foreign_data_wrapper'::regclass, oid, NULL FROM pg_foreign_data_wrapper
    UNION ALL SELECT 'pg_foreign_server'::regclass, oid, NULL FROM pg_foreign_server
    UNION ALL SELECT 'pg_language'::regclass, oid, NULL FROM pg_language
    UNION ALL SELECT 'pg_cast'::regclass, oid, NULL FROM pg_cast
  ) o, LATERAL pg_identify_object(class, oid, 0) i
  WHERE oid >= 16384 AND (space IS NULL OR space IN (SELECT oid FROM n))
    AND (class, oid) NOT IN (SELECT classid, objid FROM extension_member)
)
SELECT json_build_object('kind', kind, 'object', object, 'part', part, 'value', value)
FROM fact WHERE value <> '' ORDER BY kind, object, part;
