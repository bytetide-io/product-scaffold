CREATE VIEW api.approvals WITH (security_invoker = true) AS
SELECT id, title, state FROM app.approval;
COMMENT ON VIEW api.approvals IS 'Approvals marked as public samples.';
GRANT SELECT ON api.approvals TO app_anon;
