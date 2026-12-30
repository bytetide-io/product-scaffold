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
ALTER TABLE app.job_kind ENABLE ROW LEVEL SECURITY;
ALTER TABLE app.job_kind FORCE ROW LEVEL SECURITY;
CREATE POLICY kind_owner ON app.job_kind TO app_owner USING (true);
CREATE POLICY kind_worker ON app.job_kind FOR SELECT TO app_worker_command USING (true);
GRANT SELECT ON app.job_kind TO app_worker_command;
