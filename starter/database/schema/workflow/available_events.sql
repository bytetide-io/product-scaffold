-- Lets a page offer only events the chart accepts. Sending one checks again.
CREATE FUNCTION workflow.available_events(p_workflow text, p_version text, p_state text) RETURNS text[]
LANGUAGE sql STABLE
BEGIN ATOMIC
  SELECT coalesce(array_agg(event ORDER BY event), '{}') FROM workflow.transition
  WHERE (workflow, version, from_state) = (p_workflow, p_version, p_state) AND to_version = version;
END;
COMMENT ON FUNCTION workflow.available_events(text, text, text) IS 'Events a state accepts from a user.';
GRANT EXECUTE ON FUNCTION workflow.available_events(text, text, text) TO app_member;
