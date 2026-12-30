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
COMMENT ON TABLE app.delivery_attempt IS 'Each try at sending a delivery and how the provider answered.';
CREATE POLICY attempt_command ON app.delivery_attempt TO app_dispatcher_command USING (true);
GRANT SELECT, INSERT, UPDATE ON app.delivery_attempt TO app_dispatcher_command;
-- The worker logs these totals every minute and the alerts in Terraform read the log.
-- "failed" counts every failure ever, so alerts use "recently_failed".
CREATE INDEX delivery_attempt_ended ON app.delivery_attempt(ended_at);
