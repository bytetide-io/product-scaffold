SET ROLE app_dispatcher_command;
CREATE FUNCTION api.finish_delivery(p_id uuid,p_lease uuid,p_status integer) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE
  outcome text;
BEGIN
  IF p_status IS NULL OR (p_status <> 0 AND p_status NOT BETWEEN 100 AND 599) THEN
    RAISE EXCEPTION 'invalid provider status' USING ERRCODE = '22023';
  END IF;
  UPDATE app.delivery SET lease = NULL,
    status = CASE WHEN p_status BETWEEN 200 AND 299 THEN 'sent'
      WHEN attempts < 5 AND (p_status IN (0,408,429) OR p_status >= 500) THEN 'pending'
      ELSE 'failed' END,
    due_at = clock_timestamp() + interval '10 seconds' * (1 << (attempts - 1))
  WHERE id = p_id AND lease = p_lease AND due_at > clock_timestamp()
  RETURNING status INTO outcome;
  IF NOT FOUND THEN RAISE EXCEPTION 'expired lease' USING ERRCODE = 'PT409'; END IF;
  UPDATE app.delivery_attempt SET ended_at = clock_timestamp(), http_status = p_status WHERE token = p_lease;
  RETURN outcome;
END;
$$;
COMMENT ON FUNCTION api.finish_delivery(uuid, uuid, integer) IS
  'Report the provider''s answer to a leased notification and decide whether to retry.';
GRANT EXECUTE ON FUNCTION api.finish_delivery(uuid, uuid, integer) TO app_dispatcher;
