CREATE TABLE app.job_attempt (
  job_id uuid NOT NULL REFERENCES app.job ON DELETE CASCADE,
  attempt integer NOT NULL,
  started_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  ended_at timestamptz,
  status_code integer CHECK (status_code = 0 OR status_code BETWEEN 100 AND 599),
  PRIMARY KEY (job_id, attempt)
);
COMMENT ON TABLE app.job_attempt IS 'Each try at a job and how it ended.';
ALTER TABLE app.job_attempt ENABLE ROW LEVEL SECURITY;
ALTER TABLE app.job_attempt FORCE ROW LEVEL SECURITY;
CREATE POLICY attempt_owner ON app.job_attempt TO app_owner USING (true);
CREATE POLICY attempt_worker ON app.job_attempt TO app_worker_command USING (true);
GRANT SELECT, INSERT, UPDATE ON app.job_attempt TO app_worker_command;
