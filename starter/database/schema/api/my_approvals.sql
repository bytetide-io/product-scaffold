CREATE VIEW api.my_approvals WITH (security_invoker = true) AS
SELECT id, title, state, workflow.available_events(workflow, version, state) AS events FROM app.approval;
COMMENT ON VIEW api.my_approvals IS 'Approvals assigned to the signed-in reviewer, with the events they may send now.';
GRANT SELECT ON api.my_approvals TO app_member;
