BEGIN;
SELECT name, enabled, purpose FROM app.feature WHERE false;
ROLLBACK;
