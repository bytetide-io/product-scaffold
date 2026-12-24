BEGIN;
-- The queue counters below call this command as app_owner.
GRANT EXECUTE ON FUNCTION api.delivery_metrics() TO app_owner;
CREATE SCHEMA observability AUTHORIZATION app_owner;
SET LOCAL ROLE app_owner;
SET LOCAL search_path = pg_catalog, pg_temp;

-- Operator views use owner rights and explicit projections. The observer has
-- no access to event bodies, receipt keys, tenant assignments or lease tokens.
CREATE VIEW observability.state_durations AS
SELECT s.shard_id, s.state_machine_id AS machine_id, c.name AS workflow,
       array_to_string(c.version::integer[],'.') AS version, s.state_id, d.is_final,
       s.entered_at, s.exited_at,
       extract(epoch FROM coalesce(s.exited_at, statement_timestamp()) - s.entered_at) AS seconds
FROM fsm.state_machine_state s
JOIN fsm.statechart c ON c.id = s.statechart_id
JOIN fsm.state d ON (d.statechart_id,d.id) = (s.statechart_id,s.state_id);

-- A terminal state may have no exit timestamp. It is not pending work.
CREATE VIEW observability.active_machines AS
SELECT DISTINCT shard_id, machine_id, workflow, version
FROM observability.state_durations WHERE exited_at IS NULL AND NOT is_final;

CREATE VIEW observability.machine_events AS
SELECT shard_id, state_machine_id AS machine_id, id AS event_id, name, created_at, handled_at
FROM fsm.state_machine_event;

CREATE VIEW observability.deliveries AS
SELECT a.machine_shard AS shard_id, a.machine_id, d.id AS delivery_id,
       d.created_at, d.status, d.attempts,
       CASE WHEN d.status IN ('pending','leased') THEN d.due_at END AS due_at
FROM app.delivery d JOIN app.approval a ON a.id = d.approval_id;

CREATE VIEW observability.delivery_attempts AS
SELECT delivery_id, started_at, ended_at, http_status,
       CASE WHEN ended_at IS NULL THEN 'open'
            WHEN http_status IS NULL THEN 'expired'
            WHEN http_status = 0 THEN 'transport_error'
            ELSE 'response' END AS result
FROM app.delivery_attempt;

CREATE VIEW observability.failed_deliveries AS
SELECT shard_id, machine_id, delivery_id, created_at, attempts
FROM observability.deliveries WHERE status = 'failed';

-- Reuse the existing queue counters. A due job differs from a scheduled retry.
CREATE FUNCTION observability.queue_counters() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp
AS $$ SELECT api.delivery_metrics() $$;
GRANT EXECUTE ON FUNCTION observability.queue_counters() TO app_observer;

CREATE VIEW observability.delivery_health AS
SELECT observability.queue_counters() AS counters,
       (SELECT count(*) FROM app.delivery
        WHERE status = 'pending' AND due_at <= statement_timestamp()) AS ready;

GRANT USAGE ON SCHEMA observability TO app_observer;
GRANT SELECT ON ALL TABLES IN SCHEMA observability TO app_observer;
COMMIT;
