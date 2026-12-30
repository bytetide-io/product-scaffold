-- Subjects and tenants come from verified JWTs. Missing claims match nothing.
CREATE FUNCTION app.is_assignee(p_tenant uuid, p_reviewer text) RETURNS boolean
LANGUAGE sql STABLE AS $$
  SELECT p_tenant::text = nullif(pg_catalog.current_setting('request.jwt.claims', true), '')::jsonb->>'tenant'
     AND p_reviewer = nullif(pg_catalog.current_setting('request.jwt.claims', true), '')::jsonb->>'sub'
$$;
COMMENT ON FUNCTION app.is_assignee(uuid, text) IS 'Is the signed-in user this reviewer in this tenant?';
GRANT EXECUTE ON FUNCTION app.is_assignee(uuid, text) TO app_member, app_member_command;
