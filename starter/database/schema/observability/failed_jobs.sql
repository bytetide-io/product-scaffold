CREATE VIEW observability.failed_jobs AS
SELECT kind, item_id, job_id, created_at, finished_at, attempts
FROM observability.jobs WHERE status = 'failed';
COMMENT ON VIEW observability.failed_jobs IS 'Jobs that ran out of retries or were refused.';
GRANT SELECT ON observability.failed_jobs TO app_observer;
