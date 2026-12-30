SET ROLE app_dispatcher_command;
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
COMMENT ON FUNCTION api.claim_delivery() IS 'Lease the next notification that is due for one minute.';
GRANT EXECUTE ON FUNCTION api.claim_delivery() TO app_dispatcher;
