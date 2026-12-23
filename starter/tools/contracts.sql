SELECT json_agg(json_build_array(a.attname,t.typname) ORDER BY a.attnum)
FROM pg_attribute a JOIN pg_type t ON t.oid = a.atttypid
WHERE a.attrelid = 'api.approvals'::regclass AND a.attnum > 0 AND NOT a.attisdropped;
