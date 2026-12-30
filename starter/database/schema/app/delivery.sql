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
COMMENT ON TABLE app.delivery IS
  'Outbox of notifications to send after an approval. The worker leases a job, sends it and reports the outcome.';
-- The dispatcher works on the whole queue, but on nothing else.
CREATE POLICY delivery_command ON app.delivery TO app_dispatcher_command USING (true);
GRANT SELECT, UPDATE ON app.delivery TO app_dispatcher_command;
