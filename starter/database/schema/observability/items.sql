-- Operator views use owner rights and explicit projections. The observer has
-- no access to titles, request keys, tenant assignments or lease tokens.
-- For a new workflow, add a UNION ALL branch here and in item_events. The other views
-- follow from them.
CREATE VIEW observability.items AS
SELECT workflow, version, id AS item_id, state, created_at FROM app.approval;
COMMENT ON VIEW observability.items IS 'Every item that follows a statechart, with its current state.';
GRANT SELECT ON observability.items TO app_observer;
