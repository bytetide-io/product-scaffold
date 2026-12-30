SET ROLE app_worker_command;
-- For the settings, see claim.sql.
CREATE FUNCTION worker.extend(p_id uuid, p_lease uuid) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp
SET jit = off SET enable_seqscan = off AS $$
BEGIN
  UPDATE app.job j SET due_at = clock_timestamp() + (SELECT k.lease FROM app.job_kind k WHERE k.kind = j.kind)
  WHERE j.id = p_id AND j.lease = p_lease AND j.due_at > clock_timestamp()
    AND clock_timestamp() < (
      SELECT a.started_at + k.time_limit FROM app.job_attempt a, app.job_kind k
      WHERE (a.job_id, a.attempt) = (j.id, j.attempts) AND k.kind = j.kind);
  RETURN FOUND;
END;
$$;
COMMENT ON FUNCTION worker.extend(uuid, uuid) IS
  'Renew the lease on a job that is still running. False means stop, because the lease or the time ran out.';
GRANT EXECUTE ON FUNCTION worker.extend(uuid, uuid) TO app_worker;
