BEGIN;
CREATE SCHEMA workflow AUTHORIZATION app_owner;
SET LOCAL ROLE app_owner;
COMMENT ON SCHEMA workflow IS 'Statecharts as plain tables, shared by every workflow.';

-- make charts-generate writes these rows from charts/*.scxml. An item always has one
-- stored state. With parallel states that is a combination such as legal_done+finance_open.
-- Substates are already resolved: each event leads from one stored state to the next.
-- A deployed version never changes.
CREATE TABLE workflow.chart (
  workflow text NOT NULL,
  version text NOT NULL CHECK (version ~ '^(0|[1-9]\d{0,5})\.(0|[1-9]\d{0,5})\.(0|[1-9]\d{0,5})$'),
  PRIMARY KEY (workflow, version)
);
CREATE TABLE workflow.state (
  workflow text NOT NULL,
  version text NOT NULL,
  state text NOT NULL,
  active text[] NOT NULL CHECK (cardinality(active) > 0),
  is_start boolean NOT NULL,
  is_final boolean NOT NULL,
  PRIMARY KEY (workflow, version, state),
  FOREIGN KEY (workflow, version) REFERENCES workflow.chart
);
CREATE UNIQUE INDEX state_one_start ON workflow.state(workflow, version) WHERE is_start;
CREATE TABLE workflow.transition (
  workflow text NOT NULL,
  version text NOT NULL,
  from_state text NOT NULL,
  event text NOT NULL,
  to_version text NOT NULL,
  to_state text NOT NULL,
  PRIMARY KEY (workflow, version, from_state, event),
  UNIQUE (workflow, version, from_state, event, to_version, to_state),
  FOREIGN KEY (workflow, version, from_state) REFERENCES workflow.state,
  FOREIGN KEY (workflow, to_version, to_state) REFERENCES workflow.state,
  -- Chart events are simple names, so nobody can send an upgrade by accident.
  CHECK ((to_version <> version) = (event LIKE 'upgrade.%'))
);
COMMENT ON TABLE workflow.chart IS 'Every deployed version of every statechart. New items use the highest version.';
COMMENT ON TABLE workflow.state IS 'States an item can be in. Active lists every chart state that holds then, including the states around the innermost ones.';
COMMENT ON TABLE workflow.transition IS
  'Which event leads from a state to which other state. Upgrades to another version are transitions too.';

ALTER TABLE workflow.chart ENABLE ROW LEVEL SECURITY;
ALTER TABLE workflow.chart FORCE ROW LEVEL SECURITY;
ALTER TABLE workflow.state ENABLE ROW LEVEL SECURITY;
ALTER TABLE workflow.state FORCE ROW LEVEL SECURITY;
ALTER TABLE workflow.transition ENABLE ROW LEVEL SECURITY;
ALTER TABLE workflow.transition FORCE ROW LEVEL SECURITY;
CREATE POLICY chart_owner ON workflow.chart TO app_owner USING (true);
CREATE POLICY state_owner ON workflow.state TO app_owner USING (true);
CREATE POLICY transition_owner ON workflow.transition TO app_owner USING (true);
-- Definitions hold no product data. Offering events and resolving them needs only these.
CREATE POLICY transition_read ON workflow.transition FOR SELECT TO app_member, app_member_command USING (true);
CREATE POLICY state_read ON workflow.state FOR SELECT TO app_member, app_member_command USING (true);
GRANT SELECT ON workflow.state, workflow.transition TO app_member, app_member_command;
GRANT USAGE ON SCHEMA workflow TO app_member_command;

-- Lets a page offer only events the chart accepts. Sending one checks again.
CREATE FUNCTION workflow.available_events(p_workflow text, p_version text, p_state text) RETURNS text[]
LANGUAGE sql STABLE
BEGIN ATOMIC
  SELECT coalesce(array_agg(event ORDER BY event), '{}') FROM workflow.transition
  WHERE (workflow, version, from_state) = (p_workflow, p_version, p_state) AND to_version = version;
END;
COMMENT ON FUNCTION workflow.available_events(text, text, text) IS 'Events a state accepts from a user.';
GRANT EXECUTE ON FUNCTION workflow.available_events(text, text, text) TO app_member;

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

-- The functions below run as triggers on an item table and its event table. Nobody
-- can call them, and attach at the end connects them. Recording an event is the only
-- way to move an item, so its history is always complete.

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
COMMENT ON FUNCTION workflow.start_item() IS
  'Puts a new item in the first state. Owner rights reviewed: it reads only statechart definitions.';
COMMENT ON FUNCTION workflow.keep_event() IS
  'Refuses to change history. Owner rights reviewed: it only looks up whether the item still exists.';
COMMENT ON FUNCTION workflow.lock_item() IS
  'Locks the item an event is for. Owner rights reviewed: it changes and returns nothing, and resolve_event checks access next.';
COMMENT ON FUNCTION workflow.move_item() IS
  'Moves an item to where its last event led. Owner rights reviewed: resolve_event has checked access and chosen the state.';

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
COMMIT;
