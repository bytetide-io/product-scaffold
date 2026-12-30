-- Explicit grants per tenant, subject and approval.
CREATE TABLE app.assignment (
  approval_id uuid PRIMARY KEY REFERENCES app.approval,
  tenant_id uuid NOT NULL,
  reviewer text NOT NULL CHECK (reviewer <> '')
);
CREATE INDEX assignment_reviewer ON app.assignment(reviewer, (tenant_id::text));
COMMENT ON TABLE app.assignment IS 'The one reviewer, within a tenant, who may see and decide an approval.';
ALTER TABLE app.assignment ENABLE ROW LEVEL SECURITY;
ALTER TABLE app.assignment FORCE ROW LEVEL SECURITY;
CREATE POLICY assignment_owner ON app.assignment TO app_owner USING (true);
CREATE POLICY assignment_self ON app.assignment FOR SELECT TO app_member, app_member_command
  USING (app.is_assignee(tenant_id, reviewer));
GRANT SELECT ON app.assignment TO app_member, app_member_command;
