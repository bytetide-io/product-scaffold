-- A combination of parallel states is stored under a joined name. This tells whether one
-- of them holds, without taking the name apart: 'legal_done' = ANY (workflow.active_states(...)).
CREATE FUNCTION workflow.active_states(p_workflow text, p_version text, p_state text) RETURNS text[]
LANGUAGE sql STABLE
BEGIN ATOMIC
  SELECT active FROM workflow.state WHERE (workflow, version, state) = (p_workflow, p_version, p_state);
END;
COMMENT ON FUNCTION workflow.active_states(text, text, text) IS
  'Every chart state that holds while an item is in this stored state.';
GRANT EXECUTE ON FUNCTION workflow.active_states(text, text, text) TO app_member, app_member_command;
