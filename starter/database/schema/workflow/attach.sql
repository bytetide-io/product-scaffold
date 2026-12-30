-- Connects the trigger functions in this folder to an item table and its event table.
-- Nobody can call them. Recording an event is the only way to move an item, so its
-- history is always complete.
CREATE FUNCTION workflow.attach(p_workflow text, p_item regclass, p_event regclass) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $$
BEGIN
  -- The keys keep a state or event that no chart defines out of the tables.
  IF NOT EXISTS (SELECT FROM pg_constraint WHERE contype = 'f'
      AND conrelid = p_item AND confrelid = 'workflow.state'::regclass)
    OR NOT EXISTS (SELECT FROM pg_constraint WHERE contype = 'f'
      AND conrelid = p_event AND confrelid = 'workflow.transition'::regclass AND cardinality(conkey) = 6)
    OR NOT EXISTS (SELECT FROM pg_constraint WHERE contype = 'f'
      AND conrelid = p_event AND confrelid = p_item) THEN
    RAISE EXCEPTION '% needs a foreign key to workflow.state, and % needs keys to % and to all of workflow.transition',
      p_item, p_event, p_item;
  END IF;
  EXECUTE format('CREATE TRIGGER _workflow_start BEFORE INSERT ON %s
    FOR EACH ROW EXECUTE FUNCTION workflow.start_item(%L)', p_item, p_workflow);
  EXECUTE format('CREATE TRIGGER _workflow_guard BEFORE UPDATE ON %s
    FOR EACH ROW WHEN ((OLD.version, OLD.state) IS DISTINCT FROM (NEW.version, NEW.state))
    EXECUTE FUNCTION workflow.guard_item(%L)', p_item, p_event);
  EXECUTE format('CREATE TRIGGER _workflow_1_lock BEFORE INSERT ON %s
    FOR EACH ROW EXECUTE FUNCTION workflow.lock_item(%L)', p_event, p_item);
  EXECUTE format('CREATE TRIGGER _workflow_2_resolve BEFORE INSERT ON %s
    FOR EACH ROW EXECUTE FUNCTION workflow.resolve_event(%L, %L)', p_event, p_item, p_workflow);
  EXECUTE format('CREATE TRIGGER _workflow_keep BEFORE UPDATE OR DELETE ON %s
    FOR EACH ROW EXECUTE FUNCTION workflow.keep_event(%L)', p_event, p_item);
  EXECUTE format('CREATE TRIGGER _workflow_keep_all BEFORE TRUNCATE ON %s
    FOR EACH STATEMENT EXECUTE FUNCTION workflow.keep_event(%L)', p_event, p_item);
  -- PostgreSQL runs triggers by name. This one sorts first, so yours find the item moved.
  EXECUTE format('CREATE TRIGGER _workflow_move AFTER INSERT ON %s
    FOR EACH ROW EXECUTE FUNCTION workflow.move_item(%L)', p_event, p_item);
END;
$$;
COMMENT ON FUNCTION workflow.attach(text, regclass, regclass) IS
  'Makes an item table follow a statechart. Call it once in the migration that creates the item table and its event table.';
