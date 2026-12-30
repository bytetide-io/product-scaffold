-- A new item starts at the beginning of the latest version.
CREATE FUNCTION workflow.start_item() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
BEGIN
  SELECT s.version, s.state INTO NEW.version, NEW.state FROM workflow.state s
  WHERE s.workflow = TG_ARGV[0] AND s.is_start
  ORDER BY string_to_array(s.version, '.')::int[] DESC LIMIT 1;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'no statechart is deployed for %', TG_ARGV[0] USING ERRCODE = '23503';
  END IF;
  RETURN NEW;
END;
$$;
COMMENT ON FUNCTION workflow.start_item() IS
  'Puts a new item in the first state. Owner rights reviewed: it reads only statechart definitions.';
