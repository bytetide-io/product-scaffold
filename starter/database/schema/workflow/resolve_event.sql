-- Runs with the rights of whoever sends the event, so row-level security on the item
-- decides who may move it. Fills in what the statechart says happens.
CREATE FUNCTION workflow.resolve_event() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $$
DECLARE
  earlier text;
  last_version text;
  last_state text;
BEGIN
  EXECUTE format('SELECT version, state FROM %s WHERE id = $1', TG_ARGV[0])
    INTO NEW.version, NEW.from_state USING NEW.item_id;
  IF NEW.version IS NULL THEN
    RAISE EXCEPTION 'item unavailable' USING ERRCODE = 'PT403';
  END IF;
  EXECUTE format('SELECT event FROM %s WHERE (item_id, request_key) = ($1, $2)', TG_RELID::regclass)
    INTO earlier USING NEW.item_id, NEW.request_key;
  IF earlier = NEW.event THEN
    RETURN NULL; -- A retry. The first result is already recorded.
  ELSIF earlier IS NOT NULL THEN
    RAISE EXCEPTION 'request key already used for another event' USING ERRCODE = 'PT409';
  END IF;
  -- One statement can record several events for an item, before the item itself moves.
  EXECUTE format('SELECT seq, to_version, to_state FROM %s WHERE item_id = $1 ORDER BY seq DESC LIMIT 1', TG_RELID::regclass)
    INTO NEW.seq, last_version, last_state USING NEW.item_id;
  NEW.seq := coalesce(NEW.seq, 0) + 1;
  NEW.version := coalesce(last_version, NEW.version);
  NEW.from_state := coalesce(last_state, NEW.from_state);
  SELECT t.to_version, t.to_state INTO NEW.to_version, NEW.to_state FROM workflow.transition t
  WHERE (t.workflow, t.version, t.from_state, t.event) = (TG_ARGV[1], NEW.version, NEW.from_state, NEW.event)
    -- Only a migration, which runs as the table's owner, moves items to another version.
    AND (t.to_version = t.version OR pg_has_role(current_user,
      (SELECT relowner FROM pg_class WHERE oid = TG_RELID), 'USAGE'));
  IF NOT FOUND THEN
    RAISE EXCEPTION 'transition refused' USING ERRCODE = 'PT409';
  END IF;
  NEW.at := clock_timestamp();
  RETURN NEW;
END;
$$;
