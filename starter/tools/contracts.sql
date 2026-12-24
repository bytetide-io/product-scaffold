SELECT json_object_agg(view, columns ORDER BY view) FROM (
  SELECT c.relname AS view, json_agg(json_build_array(a.attname,t.typname) ORDER BY a.attnum) AS columns
  FROM pg_class c JOIN pg_attribute a ON a.attrelid = c.oid AND a.attnum > 0 AND NOT a.attisdropped
  JOIN pg_type t ON t.oid = a.atttypid
  WHERE c.relnamespace = 'api'::regnamespace AND c.relkind = 'v'
  GROUP BY c.relname
) views;
