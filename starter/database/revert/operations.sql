BEGIN;
CREATE OR REPLACE FUNCTION api.claim_delivery() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE
  job app.delivery%ROWTYPE;
BEGIN
  SELECT * INTO job FROM app.delivery
  WHERE status IN ('pending','leased') AND due_at <= statement_timestamp()
  ORDER BY due_at,id LIMIT 1 FOR UPDATE SKIP LOCKED;
  IF NOT FOUND THEN RETURN NULL; END IF;
  IF job.lease IS NOT NULL THEN
    UPDATE app.delivery_attempt SET ended_at = clock_timestamp() WHERE token = job.lease;
  END IF;
  IF job.attempts >= 5 THEN
    UPDATE app.delivery SET status = 'failed', lease = NULL WHERE id = job.id;
    RETURN NULL;
  END IF;
  UPDATE app.delivery SET lease = gen_random_uuid(), status = 'leased',
    attempts = attempts + 1, due_at = clock_timestamp() + interval '1 minute'
    WHERE id = job.id RETURNING * INTO job;
  INSERT INTO app.delivery_attempt(delivery_id,token) VALUES (job.id,job.lease);
  RETURN jsonb_build_object('id',job.id,'lease',job.lease,'approval_id',job.approval_id);
END;
$$;
CREATE OR REPLACE FUNCTION api.delivery_metrics() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
  SELECT jsonb_build_object('pending', count(*) FILTER (WHERE status = 'pending'),
    'leased',count(*) FILTER (WHERE status = 'leased'),
    'expired',count(*) FILTER (WHERE status = 'leased' AND due_at <= now()),
    'failed',count(*) FILTER (WHERE status = 'failed'),
    'sent',count(*) FILTER (WHERE status = 'sent'),
    'retries',coalesce(sum(greatest(attempts-1,0)),0),
    'oldest_seconds',coalesce(extract(epoch FROM now()-min(created_at)
      FILTER (WHERE status IN ('pending','leased'))),0))
  FROM app.delivery
$$;
SET LOCAL ROLE app_owner;
DROP INDEX app.delivery_attempt_ended;
DROP TABLE app.feature;
COMMIT;
