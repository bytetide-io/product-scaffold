BEGIN;
SELECT 1 / (count(*) = 1)::int FROM pg_trigger
WHERE tgrelid = 'app.approval_event'::regclass AND tgname = 'approval_notification';
ROLLBACK;
