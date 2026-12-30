SET ROLE app_member_command;
CREATE FUNCTION api.review(p_id uuid, p_event text, p_request_key uuid) RETURNS text
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
  INSERT INTO app.approval_event(item_id, request_key, event) VALUES (p_id, p_request_key, p_event);
  SELECT to_state FROM app.approval_event WHERE (item_id, request_key) = (p_id, p_request_key);
$$;
COMMENT ON FUNCTION api.review(uuid, text, uuid) IS
  'Send an event such as approve to an assigned approval. Repeat the request key to retry safely.';
GRANT EXECUTE ON FUNCTION api.review(uuid, text, uuid) TO app_member;
