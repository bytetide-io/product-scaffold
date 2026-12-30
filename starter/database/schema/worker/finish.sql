SET ROLE app_worker_command;
-- For the settings, see claim.sql.
CREATE FUNCTION worker.finish(p_id uuid, p_lease uuid, p_status integer, p_result jsonb DEFAULT NULL) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp
SET jit = off SET enable_seqscan = off AS $$
DECLARE
  held app.job%ROWTYPE;
  outcome text;
BEGIN
  IF p_status IS NULL OR (p_status <> 0 AND p_status NOT BETWEEN 100 AND 599) THEN
    RAISE EXCEPTION 'invalid job status' USING ERRCODE = '22023';
  END IF;
  SELECT * INTO held FROM app.job WHERE id = p_id AND lease = p_lease AND due_at > clock_timestamp() FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'expired lease' USING ERRCODE = 'PT409'; END IF;
  outcome := CASE WHEN p_status BETWEEN 200 AND 299 THEN 'done'
    WHEN (p_status IN (0,408,429) OR p_status >= 500)
      AND held.attempts < (SELECT max_attempts FROM app.job_kind WHERE kind = held.kind) THEN 'pending'
    ELSE 'failed' END;
  UPDATE app.job_attempt SET ended_at = clock_timestamp(), status_code = p_status
  WHERE (job_id, attempt) = (p_id, held.attempts);
  UPDATE app.job SET status = outcome, lease = NULL,
    result = CASE WHEN outcome = 'done' THEN p_result END,
    finished_at = CASE WHEN outcome <> 'pending' THEN clock_timestamp() END,
    due_at = clock_timestamp() + least(interval '10 seconds' * (1 << (held.attempts - 1)), interval '1 hour')
  WHERE id = p_id;
  RETURN outcome;
END;
$$;
COMMENT ON FUNCTION worker.finish(uuid, uuid, integer, jsonb) IS
  'Report how a job ended, as an HTTP status, and decide whether to retry. 0 means no answer.';
GRANT EXECUTE ON FUNCTION worker.finish(uuid, uuid, integer, jsonb) TO app_worker;
