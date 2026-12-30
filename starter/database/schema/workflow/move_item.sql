CREATE FUNCTION workflow.move_item() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE
  moved bigint;
BEGIN
  EXECUTE format('UPDATE %s SET (version, state) = (SELECT to_version, to_state FROM %s
    WHERE item_id = $1 ORDER BY seq DESC LIMIT 1) WHERE id = $1', TG_ARGV[0], TG_RELID::regclass) USING NEW.item_id;
  GET DIAGNOSTICS moved = ROW_COUNT;
  IF moved <> 1 THEN
    RAISE EXCEPTION 'the owner of % cannot see the item. Add a policy for %', TG_ARGV[0], current_user USING ERRCODE = '55000';
  END IF;
  RETURN NULL;
END;
$$;
COMMENT ON FUNCTION workflow.move_item() IS
  'Moves an item to where its last event led. Owner rights reviewed: resolve_event has checked access and chosen the state.';
