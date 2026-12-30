-- Refuses a state that the item's last event did not lead to, even from the owner.
CREATE FUNCTION workflow.guard_item() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $$
DECLARE
  agrees boolean;
BEGIN
  EXECUTE format('SELECT (to_version, to_state) = ($2, $3) FROM %s WHERE item_id = $1 ORDER BY seq DESC LIMIT 1',
    TG_ARGV[0]) INTO agrees USING NEW.id, NEW.version, NEW.state;
  IF agrees IS NOT TRUE THEN
    RAISE EXCEPTION 'record an event in % to change the state', TG_ARGV[0] USING ERRCODE = '55000';
  END IF;
  RETURN NEW;
END;
$$;
