SET ROLE app_worker_command;
-- PostgreSQL plans a query while the queue is empty, when reading the whole table looks
-- cheapest, and keeps that plan when a backlog arrives. So these commands may only use
-- indexes, and look jobs up by ID instead of joining to them, which could read them all.
-- A large backlog also makes the estimate high enough to compile each query, which takes
-- longer than running it, so that is off too.

-- p_running holds the kinds this worker handles and how many of each it is running,
-- such as {"approval_notification": 3}. An expired lease is also how a job survives a crash.
CREATE FUNCTION worker.claim(p_running jsonb)
RETURNS TABLE (id uuid, kind text, item_id uuid, payload jsonb, lease uuid, attempt integer, lease_seconds integer)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp
SET jit = off SET enable_seqscan = off SET enable_bitmapscan = off SET enable_sort = off
SET enable_hashjoin = off SET enable_mergejoin = off AS $$
BEGIN
  RETURN QUERY
  WITH due AS MATERIALIZED (
    SELECT j.id, j.lease IS NOT NULL AS expired, j.attempts >= k.max_attempts AS exhausted
    FROM jsonb_each_text(p_running) r
    JOIN app.job_kind k ON k.kind = r.key
    JOIN app.feature f ON f.name = k.kind AND f.enabled
    CROSS JOIN LATERAL (
      SELECT q.id, q.attempts, q.lease FROM app.job q
      WHERE q.kind = k.kind AND q.status IN ('pending','leased') AND q.due_at <= statement_timestamp()
      ORDER BY q.due_at, q.id LIMIT greatest(k.slots - r.value::integer, 0)
      FOR UPDATE SKIP LOCKED
    ) j
  ), closed AS (
    UPDATE app.job_attempt a SET ended_at = clock_timestamp()
    WHERE a.job_id = ANY (ARRAY(SELECT d.id FROM due d WHERE d.expired)) AND a.ended_at IS NULL
  ), gave_up AS (
    UPDATE app.job q SET status = 'failed', lease = NULL, finished_at = clock_timestamp()
    WHERE q.id = ANY (ARRAY(SELECT d.id FROM due d WHERE d.exhausted))
  ), leased AS (
    UPDATE app.job q SET status = 'leased', lease = gen_random_uuid(), attempts = q.attempts + 1,
      due_at = clock_timestamp() + (SELECT k.lease FROM app.job_kind k WHERE k.kind = q.kind)
    WHERE q.id = ANY (ARRAY(SELECT d.id FROM due d WHERE NOT d.exhausted))
    RETURNING q.id, q.kind, q.item_id, q.payload, q.lease, q.attempts
  ), opened AS (
    INSERT INTO app.job_attempt(job_id, attempt) SELECT l.id, l.attempts FROM leased l
  )
  SELECT l.id, l.kind, l.item_id, l.payload, l.lease, l.attempts,
    (SELECT extract(epoch FROM k.lease)::integer FROM app.job_kind k WHERE k.kind = l.kind) FROM leased l;
END;
$$;
COMMENT ON FUNCTION worker.claim(jsonb) IS 'Lease the jobs that are due, up to the free slots of each kind.';
GRANT EXECUTE ON FUNCTION worker.claim(jsonb) TO app_worker;
