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
