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
ALTER TABLE app.job ENABLE ROW LEVEL SECURITY;
ALTER TABLE app.job FORCE ROW LEVEL SECURITY;
CREATE POLICY job_owner ON app.job TO app_owner USING (true);
-- The worker's commands reach the whole queue, but nothing else.
CREATE POLICY job_worker ON app.job TO app_worker_command USING (true);
GRANT SELECT, UPDATE, DELETE ON app.job TO app_worker_command;
