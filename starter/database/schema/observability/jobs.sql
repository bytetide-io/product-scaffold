CREATE VIEW observability.jobs AS
SELECT kind, item_id, id AS job_id, created_at, status, attempts, finished_at,
       CASE WHEN status IN ('pending','leased') THEN due_at END AS due_at
FROM app.job;
COMMENT ON VIEW observability.jobs IS 'Background jobs with their status and next due time.';
GRANT SELECT ON observability.jobs TO app_observer;
