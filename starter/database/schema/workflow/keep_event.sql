-- History never changes. Deleting an item may take its history along.
CREATE FUNCTION workflow.keep_event() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE
  remains boolean;
BEGIN
  IF TG_OP = 'DELETE' THEN
    EXECUTE format('SELECT EXISTS (SELECT FROM %s WHERE id = $1)', TG_ARGV[0]) INTO remains USING OLD.item_id;
  END IF;
  IF remains IS NOT FALSE THEN
    RAISE EXCEPTION 'the history of an item cannot change' USING ERRCODE = '55000';
  END IF;
  RETURN OLD;
END;
$$;
COMMENT ON FUNCTION workflow.keep_event() IS
  'Refuses to change history. Owner rights reviewed: it only looks up whether the item still exists.';
