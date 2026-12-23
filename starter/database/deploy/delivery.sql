BEGIN;
SET LOCAL search_path = pg_catalog, public, pg_temp;
SET LOCAL ROLE app_owner;
GRANT USAGE ON SCHEMA api TO app_member, app_dispatcher;

-- Explicit grants per tenant, subject and approval. Subjects come from verified JWTs.
CREATE TABLE app.assignment (
  approval_id uuid PRIMARY KEY REFERENCES app.approval,
  tenant_id uuid NOT NULL,
  reviewer text NOT NULL CHECK (reviewer <> '')
);
ALTER TABLE app.assignment ENABLE ROW LEVEL SECURITY;
ALTER TABLE app.assignment FORCE ROW LEVEL SECURITY;
CREATE POLICY assignment_owner ON app.assignment TO app_owner USING (true);

CREATE FUNCTION api.review(p_id uuid, p_event text, p_request_key uuid) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE
  claims jsonb := nullif(current_setting('request.jwt.claims', true),'')::jsonb;
BEGIN
  PERFORM 1 FROM app.assignment WHERE approval_id = p_id
    AND tenant_id::text = claims->>'tenant' AND reviewer = claims->>'sub' FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'review unavailable' USING ERRCODE = 'PT403';
  END IF;
  RETURN api.approval_event(p_id,p_event,p_request_key);
END;
$$;
GRANT EXECUTE ON FUNCTION api.review(uuid,text,uuid) TO app_member;

CREATE TABLE app.delivery (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  approval_id uuid NOT NULL,
  request_key uuid NOT NULL,
  UNIQUE (approval_id, request_key),
  FOREIGN KEY (approval_id,request_key) REFERENCES app.approval_receipt,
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

CREATE FUNCTION app.enqueue_approval() RETURNS trigger LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp AS $$
BEGIN
  INSERT INTO app.delivery(approval_id,request_key) VALUES (NEW.approval_id,NEW.request_key);
  RETURN NEW;
END;
$$;
CREATE TRIGGER approval_delivery AFTER INSERT ON app.approval_receipt
FOR EACH ROW WHEN (NEW.event = 'approve' AND NEW.result_state = 'approved')
EXECUTE FUNCTION app.enqueue_approval();

-- Lease expiry is also the retry path for a worker killed after provider acceptance.
CREATE FUNCTION api.claim_delivery() RETURNS jsonb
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
GRANT EXECUTE ON FUNCTION api.claim_delivery(), api.finish_delivery(uuid,uuid,integer) TO app_dispatcher;

-- Only aggregate metrics leave the private schema.
CREATE FUNCTION api.delivery_metrics() RETURNS jsonb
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
GRANT EXECUTE ON FUNCTION api.delivery_metrics() TO app_dispatcher;
COMMIT;
