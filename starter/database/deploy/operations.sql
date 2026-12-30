BEGIN;
SET LOCAL ROLE app_owner;

-- Switches live in the database, so turning one off needs no deployment. Insert a
-- row for each new feature, check it in the command, and delete both once it stays on.
CREATE TABLE app.feature (
  name text PRIMARY KEY CHECK (name ~ '^[a-z][a-z0-9_]*$'),
  enabled boolean NOT NULL DEFAULT false,
  purpose text NOT NULL CHECK (purpose <> '')
);
COMMENT ON TABLE app.feature IS
  'Switches that turn parts of the product on or off without a deployment.';
ALTER TABLE app.feature ENABLE ROW LEVEL SECURITY;
ALTER TABLE app.feature FORCE ROW LEVEL SECURITY;
CREATE POLICY feature_owner ON app.feature TO app_owner USING (true);
CREATE POLICY feature_command ON app.feature FOR SELECT TO app_dispatcher_command USING (true);
GRANT SELECT ON app.feature TO app_dispatcher_command;
INSERT INTO app.feature (name, enabled, purpose)
VALUES ('deliveries', true, 'Send queued notifications. Turn off to pause the worker.');

CREATE INDEX delivery_attempt_ended ON app.delivery_attempt (ended_at);

-- Replacing a function keeps its owner and grants. It takes membership in that
-- owner and CREATE on the schema, which only the migration role has together.
RESET ROLE;
CREATE OR REPLACE FUNCTION api.claim_delivery() RETURNS jsonb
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
    WHERE status IN ('pending','leased') AND due_at <= statement_timestamp()
    ORDER BY due_at,id LIMIT 1 FOR UPDATE SKIP LOCKED;
    IF NOT FOUND THEN RETURN NULL; END IF;
    IF job.lease IS NOT NULL THEN
      UPDATE app.delivery_attempt SET ended_at = clock_timestamp() WHERE token = job.lease;
    END IF;
    EXIT WHEN job.attempts < 5;
    -- Out of attempts. Close it and look for the next job.
    UPDATE app.delivery SET status = 'failed', lease = NULL WHERE id = job.id;
  END LOOP;
  UPDATE app.delivery SET lease = gen_random_uuid(), status = 'leased',
    attempts = attempts + 1, due_at = clock_timestamp() + interval '1 minute'
    WHERE id = job.id RETURNING * INTO job;
  INSERT INTO app.delivery_attempt(delivery_id,token) VALUES (job.id,job.lease);
  RETURN jsonb_build_object('id',job.id,'lease',job.lease,'approval_id',job.approval_id);
END;
$$;

-- The worker logs this every minute and the alerts in Terraform read the log.
-- "failed" counts every failure ever, so alerts use "recently_failed".
CREATE OR REPLACE FUNCTION api.delivery_metrics() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
  SELECT jsonb_build_object('pending', count(*) FILTER (WHERE status = 'pending'),
    'leased',count(*) FILTER (WHERE status = 'leased'),
    'expired',count(*) FILTER (WHERE status = 'leased' AND due_at <= now()),
    'failed',count(*) FILTER (WHERE status = 'failed'),
    'sent',count(*) FILTER (WHERE status = 'sent'),
    'retries',coalesce(sum(greatest(attempts-1,0)),0),
    'oldest_seconds',coalesce(extract(epoch FROM now()-min(created_at)
      FILTER (WHERE status IN ('pending','leased'))),0),
    'recently_failed',(SELECT count(DISTINCT d.id) FROM app.delivery_attempt a
      JOIN app.delivery d ON d.id = a.delivery_id
      WHERE a.ended_at > now() - interval '15 minutes' AND d.status = 'failed'),
    'paused',NOT EXISTS (SELECT FROM app.feature WHERE name = 'deliveries' AND enabled))
  FROM app.delivery
$$;
COMMIT;
