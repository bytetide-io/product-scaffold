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
COMMENT ON VIEW observability.state_durations IS 'How long each item spent in each state.';
GRANT SELECT ON observability.state_durations TO app_observer;
