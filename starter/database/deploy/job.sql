BEGIN;
SET LOCAL ROLE app_owner;
SET LOCAL search_path = pg_catalog, pg_temp;

-- Adding a kind of job takes a switch in app.feature, a row here and a handler in go/cmd/worker.
CREATE TABLE app.job_kind (
  kind text PRIMARY KEY REFERENCES app.feature,
  slots integer NOT NULL DEFAULT 10 CHECK (slots BETWEEN 1 AND 1000),
  max_attempts integer NOT NULL DEFAULT 5 CHECK (max_attempts BETWEEN 1 AND 20),
  lease interval NOT NULL DEFAULT '30 seconds' CHECK (lease BETWEEN '5 seconds' AND '1 hour'),
  time_limit interval NOT NULL DEFAULT '10 minutes' CHECK (time_limit > '0 seconds'),
  keep interval NOT NULL DEFAULT '30 days' CHECK (keep >= '0 seconds')
);
COMMENT ON TABLE app.job_kind IS
  'Each kind of background job and its limits. A change takes effect without a deployment.';
COMMENT ON COLUMN app.job_kind.slots IS 'How many of these jobs one worker runs at once. Other kinds have their own.';
COMMENT ON COLUMN app.job_kind.lease IS 'How soon a job is handed out again after its worker dies. A live worker renews it.';
COMMENT ON COLUMN app.job_kind.time_limit IS 'How long one attempt may take before it is stopped and retried.';
COMMENT ON COLUMN app.job_kind.keep IS 'How long a finished job stays. Failed jobs stay until someone deletes them.';

CREATE TABLE app.job (
  id uuid PRIMARY KEY DEFAULT uuidv7(),
  kind text NOT NULL REFERENCES app.job_kind,
  item_id uuid,
  request_key uuid NOT NULL DEFAULT gen_random_uuid(),
  payload jsonb NOT NULL DEFAULT '{}' CHECK (jsonb_typeof(payload) = 'object'),
  created_at timestamptz NOT NULL DEFAULT now(),
  due_at timestamptz NOT NULL DEFAULT now(),
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','leased','done','failed')),
  attempts integer NOT NULL DEFAULT 0 CHECK (attempts >= 0),
  lease uuid,
  result jsonb,
  finished_at timestamptz,
  UNIQUE NULLS NOT DISTINCT (kind, item_id, request_key),
  CHECK ((status = 'leased') = (lease IS NOT NULL)),
  CHECK ((status IN ('done','failed')) = (finished_at IS NOT NULL))
);
COMMENT ON TABLE app.job IS
  'Background work, queued in the transaction that needs it. A worker leases a job, does it and reports the outcome.';
COMMENT ON COLUMN app.job.item_id IS 'What the job is about, so its history can be traced.';
COMMENT ON COLUMN app.job.request_key IS 'Queueing the same work twice with one key is refused.';
COMMENT ON COLUMN app.job.payload IS 'Input for the worker. Store references here instead of personal data.';
COMMENT ON COLUMN app.job.due_at IS 'When to start or retry. While a job is leased, when that lease ends.';

-- Each kind has its own stretch of this index, so a backlog of one never slows another.
CREATE INDEX job_due ON app.job(kind, due_at, id) WHERE status IN ('pending','leased');
CREATE INDEX job_done ON app.job(kind, finished_at) WHERE status = 'done';
CREATE INDEX job_failed ON app.job(finished_at) WHERE status = 'failed';
CREATE INDEX job_item ON app.job(item_id) WHERE item_id IS NOT NULL;

CREATE TABLE app.job_attempt (
  job_id uuid NOT NULL REFERENCES app.job ON DELETE CASCADE,
  attempt integer NOT NULL,
  started_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  ended_at timestamptz,
  status_code integer CHECK (status_code = 0 OR status_code BETWEEN 100 AND 599),
  PRIMARY KEY (job_id, attempt)
);
COMMENT ON TABLE app.job_attempt IS 'Each try at a job and how it ended.';

ALTER TABLE app.job_kind ENABLE ROW LEVEL SECURITY;
ALTER TABLE app.job_kind FORCE ROW LEVEL SECURITY;
ALTER TABLE app.job ENABLE ROW LEVEL SECURITY;
ALTER TABLE app.job FORCE ROW LEVEL SECURITY;
ALTER TABLE app.job_attempt ENABLE ROW LEVEL SECURITY;
ALTER TABLE app.job_attempt FORCE ROW LEVEL SECURITY;
CREATE POLICY kind_owner ON app.job_kind TO app_owner USING (true);
CREATE POLICY job_owner ON app.job TO app_owner USING (true);
CREATE POLICY attempt_owner ON app.job_attempt TO app_owner USING (true);

-- The worker's commands reach the whole queue, but nothing else.
CREATE POLICY feature_worker ON app.feature FOR SELECT TO app_worker_command USING (true);
CREATE POLICY kind_worker ON app.job_kind FOR SELECT TO app_worker_command USING (true);
CREATE POLICY job_worker ON app.job TO app_worker_command USING (true);
CREATE POLICY attempt_worker ON app.job_attempt TO app_worker_command USING (true);
GRANT SELECT ON app.feature, app.job_kind TO app_worker_command;
GRANT SELECT, UPDATE, DELETE ON app.job TO app_worker_command;
GRANT SELECT, INSERT, UPDATE ON app.job_attempt TO app_worker_command;

-- The worker logs these totals every minute and the alerts in Terraform read the log.
-- They leave out finished jobs, so they stay fast. "failed" counts every failure
-- ever, so alerts use "recently_failed".
CREATE VIEW app.job_counters AS
SELECT open.*, failed.*, EXISTS (
    SELECT FROM app.job_kind k JOIN app.feature f ON f.name = k.kind WHERE NOT f.enabled) AS paused
FROM (
  SELECT count(*) FILTER (WHERE status = 'pending') AS pending,
    count(*) FILTER (WHERE status = 'pending' AND due_at <= statement_timestamp()) AS ready,
    count(*) FILTER (WHERE status = 'leased') AS leased,
    count(*) FILTER (WHERE status = 'leased' AND due_at <= statement_timestamp()) AS expired,
    greatest(coalesce(extract(epoch FROM statement_timestamp() - min(due_at)), 0), 0) AS oldest_seconds
  FROM app.job WHERE status IN ('pending','leased')
) open CROSS JOIN (
  SELECT count(*) AS failed,
    count(*) FILTER (WHERE finished_at > statement_timestamp() - interval '15 minutes') AS recently_failed
  FROM app.job WHERE status = 'failed'
) failed;
COMMENT ON VIEW app.job_counters IS
  'Queue totals for the worker and operators. Owner rights reviewed: it returns totals only.';
GRANT SELECT ON app.job_counters TO app_worker_command;

-- The worker signs in to PostgreSQL as app_worker. These commands are all it can reach,
-- and they are not in the api schema, so nobody can call them over HTTP.
GRANT USAGE, CREATE ON SCHEMA worker TO app_worker_command;
SET LOCAL ROLE app_worker_command;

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

CREATE FUNCTION worker.metrics() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
  SELECT to_jsonb(c) FROM app.job_counters c
$$;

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

COMMENT ON FUNCTION worker.claim(jsonb) IS 'Lease the jobs that are due, up to the free slots of each kind.';
COMMENT ON FUNCTION worker.extend(uuid, uuid) IS
  'Renew the lease on a job that is still running. False means stop, because the lease or the time ran out.';
COMMENT ON FUNCTION worker.finish(uuid, uuid, integer, jsonb) IS
  'Report how a job ended, as an HTTP status, and decide whether to retry. 0 means no answer.';
COMMENT ON FUNCTION worker.metrics() IS 'Counts of open and failed jobs, and how long the oldest has waited since it was due.';
COMMENT ON FUNCTION worker.purge() IS 'Delete a batch of finished jobs that are past the time their kind is kept.';
GRANT EXECUTE ON FUNCTION worker.claim(jsonb), worker.extend(uuid, uuid), worker.finish(uuid, uuid, integer, jsonb),
  worker.metrics(), worker.purge() TO app_worker;
SET LOCAL ROLE app_owner;
REVOKE CREATE ON SCHEMA worker FROM app_worker_command;
REVOKE USAGE ON SCHEMA worker FROM app_worker_command;
COMMIT;
