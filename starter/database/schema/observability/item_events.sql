CREATE VIEW observability.item_events AS
SELECT workflow, item_id, seq, event, version, from_state, to_version, to_state, at FROM app.approval_event;
COMMENT ON VIEW observability.item_events IS 'Events each item accepted and where they led.';
GRANT SELECT ON observability.item_events TO app_observer;
