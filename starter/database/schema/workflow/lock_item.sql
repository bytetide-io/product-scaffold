-- One event at a time per item. The lock needs the owner's rights, because a command
-- role may not update the item. The next trigger decides whether the caller may go on.
CREATE FUNCTION workflow.lock_item() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
BEGIN
  IF NEW.event IS NULL OR NEW.request_key IS NULL THEN
    RAISE EXCEPTION 'event and request key are required' USING ERRCODE = '22004';
  END IF;
  EXECUTE format('SELECT FROM %s WHERE id = $1 FOR NO KEY UPDATE', TG_ARGV[0]) USING NEW.item_id;
  RETURN NEW;
END;
$$;
COMMENT ON FUNCTION workflow.lock_item() IS
  'Locks the item an event is for. Owner rights reviewed: it changes and returns nothing, and resolve_event checks access next.';
