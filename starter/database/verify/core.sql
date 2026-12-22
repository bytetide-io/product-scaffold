BEGIN;
SELECT 1 / (EXISTS (SELECT FROM pg_namespace WHERE nspname = 'api'))::int;
SELECT id FROM fsm.statechart WHERE false;
ROLLBACK;
