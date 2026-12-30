BEGIN;
CREATE SCHEMA observability AUTHORIZATION app_owner;
SET LOCAL ROLE app_owner;
SET LOCAL search_path = pg_catalog, pg_temp;

-- Operator views use owner rights and explicit projections. The observer has
-- no access to titles, request keys, tenant assignments or lease tokens.
-- For a new workflow, add a UNION ALL branch to each of the first two views in a new
-- change. The rest follows from them.
CREATE VIEW observability.items AS
SELECT workflow, version, id AS item_id, state, created_at FROM app.approval;

CREATE VIEW observability.item_events AS
SELECT workflow, item_id, seq, event, version, from_state, to_version, to_state, at FROM app.approval_event;

-- An item enters its first state when it is created. Each event ends one visit and
-- starts the next.
CREATE VIEW observability.state_durations AS
SELECT v.workflow, v.version, v.item_id, v.state, s.is_final, v.entered_at, v.exited_at,
  extract(epoch FROM coalesce(v.exited_at, statement_timestamp()) - v.entered_at) AS seconds
FROM (
  SELECT workflow, version, item_id, state, entered_at,
    lead(entered_at) OVER (PARTITION BY workflow, item_id ORDER BY seq) AS exited_at
  FROM (
    SELECT workflow, to_version AS version, item_id, seq, to_state AS state, at AS entered_at
    FROM observability.item_events
    UNION ALL
    SELECT i.workflow, coalesce(e.version, i.version), i.item_id, 0, coalesce(e.from_state, i.state), i.created_at
    FROM observability.items i LEFT JOIN LATERAL (
      SELECT version, from_state FROM observability.item_events e
      WHERE (e.workflow, e.item_id) = (i.workflow, i.item_id) ORDER BY seq LIMIT 1
    ) e ON true
  ) visit
) v JOIN workflow.state s USING (workflow, version, state);

CREATE VIEW observability.active_items AS
SELECT i.workflow, i.version, i.item_id, i.state
FROM observability.items i JOIN workflow.state s USING (workflow, version, state) WHERE NOT s.is_final;

CREATE VIEW observability.deliveries AS
SELECT 'approval'::text AS workflow, approval_id AS item_id, id AS delivery_id, created_at, status, attempts,
       CASE WHEN status IN ('pending','leased') THEN due_at END AS due_at
FROM app.delivery;

CREATE VIEW observability.delivery_attempts AS
SELECT delivery_id, started_at, ended_at, http_status,
       CASE WHEN ended_at IS NULL THEN 'open'
            WHEN http_status IS NULL THEN 'expired'
            WHEN http_status = 0 THEN 'transport_error'
            ELSE 'response' END AS result
FROM app.delivery_attempt;

CREATE VIEW observability.failed_deliveries AS
SELECT workflow, item_id, delivery_id, created_at, attempts
FROM observability.deliveries WHERE status = 'failed';

CREATE VIEW observability.delivery_health AS SELECT * FROM app.delivery_counters;

COMMENT ON VIEW observability.items IS 'Every item that follows a statechart, with its current state.';
COMMENT ON VIEW observability.item_events IS 'Events each item accepted and where they led.';
COMMENT ON VIEW observability.state_durations IS 'How long each item spent in each state.';
COMMENT ON VIEW observability.active_items IS 'Items that have not reached a final state.';
COMMENT ON VIEW observability.deliveries IS 'Notifications with their status and next due time.';
COMMENT ON VIEW observability.delivery_attempts IS 'Tries at sending each notification and how they ended.';
COMMENT ON VIEW observability.failed_deliveries IS 'Notifications that ran out of retries or were refused.';
COMMENT ON VIEW observability.delivery_health IS 'Queue totals. Ready leaves out retries that wait for their turn.';

GRANT USAGE ON SCHEMA observability TO app_observer;
GRANT SELECT ON ALL TABLES IN SCHEMA observability TO app_observer;
COMMIT;
