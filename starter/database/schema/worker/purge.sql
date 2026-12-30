SET ROLE app_worker_command;
-- For the settings, see claim.sql.
CREATE FUNCTION worker.purge() RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp
SET jit = off SET enable_seqscan = off AS $$
DECLARE
  removed integer;
BEGIN
  DELETE FROM app.job WHERE id = ANY (ARRAY(
    SELECT j.id FROM app.job_kind k CROSS JOIN LATERAL (
      SELECT q.id FROM app.job q
      WHERE q.kind = k.kind AND q.status = 'done' AND q.finished_at < statement_timestamp() - k.keep
      ORDER BY q.finished_at LIMIT 1000 FOR UPDATE SKIP LOCKED
    ) j));
  GET DIAGNOSTICS removed = ROW_COUNT;
  RETURN removed;
END;
$$;
COMMENT ON FUNCTION worker.purge() IS 'Delete a batch of finished jobs that are past the time their kind is kept.';
GRANT EXECUTE ON FUNCTION worker.purge() TO app_worker;
