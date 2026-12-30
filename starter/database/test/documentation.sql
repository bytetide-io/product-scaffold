-- Say why each table, view and command exists, next to where it is created:
--   COMMENT ON TABLE app.invoice IS 'What a customer owes, and by when.';
-- PostgREST publishes the api comments and make explore shows all of them.
BEGIN;
SELECT plan(2);
SELECT is_empty($$
  SELECT c.oid::regclass FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
  WHERE c.relkind IN ('r','p','v','m','f') AND NOT c.relispartition
    AND n.nspname !~ '^pg_' AND n.nspname NOT IN ('information_schema','public','sqitch')
    AND obj_description(c.oid, 'pg_class') IS NULL
$$, 'every table and view has a comment');
SELECT is_empty($$
  SELECT p.oid::regprocedure FROM pg_proc p
  WHERE p.pronamespace IN ('api'::regnamespace, 'worker'::regnamespace) AND obj_description(p.oid, 'pg_proc') IS NULL
$$, 'every command has a comment');
SELECT * FROM finish();
ROLLBACK;
