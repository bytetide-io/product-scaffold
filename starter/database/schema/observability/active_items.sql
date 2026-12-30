CREATE VIEW observability.active_items AS
SELECT i.workflow, i.version, i.item_id, i.state
FROM observability.items i JOIN workflow.state s USING (workflow, version, state) WHERE NOT s.is_final;
COMMENT ON VIEW observability.active_items IS 'Items that have not reached a final state.';
GRANT SELECT ON observability.active_items TO app_observer;
