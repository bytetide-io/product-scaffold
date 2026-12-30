BEGIN;
SET LOCAL ROLE app_owner;
SET LOCAL search_path = pg_catalog, pg_temp;
CREATE TABLE app.delivery (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  approval_id uuid NOT NULL,
  request_key uuid NOT NULL,
  UNIQUE (approval_id, request_key),
  FOREIGN KEY (approval_id,request_key) REFERENCES app.approval_event,
  created_at timestamptz NOT NULL DEFAULT now(),
  due_at timestamptz NOT NULL DEFAULT now(),
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','leased','sent','failed')),
  attempts integer NOT NULL DEFAULT 0 CHECK (attempts BETWEEN 0 AND 5),
  lease uuid,
  CHECK ((status = 'leased') = (lease IS NOT NULL))
);
CREATE INDEX delivery_due ON app.delivery(due_at,id) WHERE status IN ('pending','leased');
ALTER TABLE app.delivery ENABLE ROW LEVEL SECURITY;
ALTER TABLE app.delivery FORCE ROW LEVEL SECURITY;
CREATE POLICY delivery_owner ON app.delivery TO app_owner USING (true);

CREATE TABLE app.delivery_attempt (
  delivery_id uuid NOT NULL REFERENCES app.delivery,
  token uuid PRIMARY KEY,
  started_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  ended_at timestamptz,
  http_status integer CHECK (http_status = 0 OR http_status BETWEEN 100 AND 599)
);
ALTER TABLE app.delivery_attempt ENABLE ROW LEVEL SECURITY;
ALTER TABLE app.delivery_attempt FORCE ROW LEVEL SECURITY;
CREATE POLICY attempt_owner ON app.delivery_attempt TO app_owner USING (true);
COMMENT ON TABLE app.delivery IS
  'Outbox of notifications to send after an approval. The worker leases a job, sends it and reports the outcome.';
COMMENT ON TABLE app.delivery_attempt IS 'Each try at sending a delivery and how the provider answered.';

-- Runs as the owner, because the role that records an event may not write to the outbox.
-- Moving an approved item to a new chart version must not notify anyone again.
CREATE FUNCTION app.enqueue_approval() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp AS $$
BEGIN
  INSERT INTO app.delivery(approval_id, request_key) VALUES (NEW.item_id, NEW.request_key);
  RETURN NULL;
END;
$$;
COMMENT ON FUNCTION app.enqueue_approval() IS
  'Queues one notification per approval. Owner rights reviewed: it copies only the keys of an event that was just accepted.';
CREATE TRIGGER approval_delivery AFTER INSERT ON app.approval_event
FOR EACH ROW WHEN (NEW.to_state = 'approved' AND NEW.from_state <> 'approved')
EXECUTE FUNCTION app.enqueue_approval();

-- The dispatcher works on the whole queue, but on nothing else.
CREATE POLICY delivery_command ON app.delivery TO app_dispatcher_command USING (true);
CREATE POLICY attempt_command ON app.delivery_attempt TO app_dispatcher_command USING (true);
GRANT SELECT, UPDATE ON app.delivery TO app_dispatcher_command;
GRANT SELECT, INSERT, UPDATE ON app.delivery_attempt TO app_dispatcher_command;

CREATE POLICY feature_command ON app.feature FOR SELECT TO app_dispatcher_command USING (true);
GRANT SELECT ON app.feature TO app_dispatcher_command;
INSERT INTO app.feature (name, enabled, purpose)
VALUES ('deliveries', true, 'Send queued notifications. Turn off to pause the worker.');

-- The worker logs these totals every minute and the alerts in Terraform read the log.
-- "failed" counts every failure ever, so alerts use "recently_failed".
CREATE INDEX delivery_attempt_ended ON app.delivery_attempt(ended_at);
CREATE VIEW app.delivery_counters AS
SELECT count(*) FILTER (WHERE status = 'pending') AS pending,
  count(*) FILTER (WHERE status = 'pending' AND due_at <= statement_timestamp()) AS ready,
  count(*) FILTER (WHERE status = 'leased') AS leased,
  count(*) FILTER (WHERE status = 'leased' AND due_at <= statement_timestamp()) AS expired,
  count(*) FILTER (WHERE status = 'failed') AS failed,
  count(*) FILTER (WHERE status = 'sent') AS sent,
  coalesce(sum(greatest(attempts - 1, 0)), 0) AS retries,
  coalesce(extract(epoch FROM statement_timestamp() - min(created_at)
    FILTER (WHERE status IN ('pending','leased'))), 0) AS oldest_seconds,
  (SELECT count(DISTINCT d.id) FROM app.delivery_attempt a JOIN app.delivery d ON d.id = a.delivery_id
    WHERE a.ended_at > statement_timestamp() - interval '15 minutes' AND d.status = 'failed') AS recently_failed,
  NOT EXISTS (SELECT FROM app.feature WHERE name = 'deliveries' AND enabled) AS paused
FROM app.delivery;
COMMENT ON VIEW app.delivery_counters IS
  'Queue totals for the worker and operators. Owner rights reviewed: it returns totals only.';
GRANT SELECT ON app.delivery_counters TO app_dispatcher_command;

GRANT USAGE, CREATE ON SCHEMA api TO app_dispatcher_command;
SET LOCAL ROLE app_dispatcher_command;
-- Lease expiry is also the retry path for a worker killed after provider acceptance.
CREATE FUNCTION api.claim_delivery() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE
  job app.delivery%ROWTYPE;
BEGIN
  -- A missing switch counts as off.
  IF NOT EXISTS (SELECT FROM app.feature WHERE name = 'deliveries' AND enabled) THEN
    RETURN NULL;
  END IF;
  LOOP
    SELECT * INTO job FROM app.delivery
    WHERE status IN ('pending','leased') AND due_at <= clock_timestamp()
    ORDER BY due_at,id LIMIT 1 FOR UPDATE SKIP LOCKED;
    IF NOT FOUND THEN RETURN NULL; END IF;
    IF job.lease IS NOT NULL THEN
      UPDATE app.delivery_attempt SET ended_at = clock_timestamp() WHERE token = job.lease;
    END IF;
    EXIT WHEN job.attempts < 5;
    -- Go on to the next job, so a job that gave up never holds back a healthy one.
    UPDATE app.delivery SET status = 'failed', lease = NULL WHERE id = job.id;
  END LOOP;
  UPDATE app.delivery SET lease = gen_random_uuid(), status = 'leased',
    attempts = attempts + 1, due_at = clock_timestamp() + interval '1 minute'
    WHERE id = job.id RETURNING * INTO job;
  INSERT INTO app.delivery_attempt(delivery_id,token) VALUES (job.id,job.lease);
  RETURN jsonb_build_object('id',job.id,'lease',job.lease,'approval_id',job.approval_id);
END;
$$;

CREATE FUNCTION api.finish_delivery(p_id uuid,p_lease uuid,p_status integer) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE
  outcome text;
BEGIN
  IF p_status IS NULL OR (p_status <> 0 AND p_status NOT BETWEEN 100 AND 599) THEN
    RAISE EXCEPTION 'invalid provider status' USING ERRCODE = '22023';
  END IF;
  UPDATE app.delivery SET lease = NULL,
    status = CASE WHEN p_status BETWEEN 200 AND 299 THEN 'sent'
      WHEN attempts < 5 AND (p_status IN (0,408,429) OR p_status >= 500) THEN 'pending'
      ELSE 'failed' END,
    due_at = clock_timestamp() + interval '10 seconds' * (1 << (attempts - 1))
  WHERE id = p_id AND lease = p_lease AND due_at > clock_timestamp()
  RETURNING status INTO outcome;
  IF NOT FOUND THEN RAISE EXCEPTION 'expired lease' USING ERRCODE = 'PT409'; END IF;
  UPDATE app.delivery_attempt SET ended_at = clock_timestamp(), http_status = p_status WHERE token = p_lease;
  RETURN outcome;
END;
$$;
-- Only totals leave the private schema.
CREATE FUNCTION api.delivery_metrics() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
  SELECT to_jsonb(c) FROM app.delivery_counters c
$$;
COMMENT ON FUNCTION api.claim_delivery() IS 'Lease the next notification that is due for one minute.';
COMMENT ON FUNCTION api.finish_delivery(uuid, uuid, integer) IS
  'Report the provider''s answer to a leased notification and decide whether to retry.';
COMMENT ON FUNCTION api.delivery_metrics() IS
  'Counts of notifications by status, with the age of the oldest unsent one.';
GRANT EXECUTE ON FUNCTION api.claim_delivery(), api.finish_delivery(uuid, uuid, integer),
  api.delivery_metrics() TO app_dispatcher;
SET LOCAL ROLE app_owner;
REVOKE USAGE, CREATE ON SCHEMA api FROM app_dispatcher_command;
COMMIT;
