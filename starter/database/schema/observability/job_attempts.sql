CREATE VIEW observability.job_attempts AS
SELECT job_id, attempt, started_at, ended_at, status_code,
       CASE WHEN ended_at IS NULL THEN 'open'
            WHEN status_code IS NULL THEN 'expired'
            WHEN status_code = 0 THEN 'no_answer'
            ELSE 'response' END AS result
FROM app.job_attempt;
COMMENT ON VIEW observability.job_attempts IS 'Tries at each job and how they ended.';
GRANT SELECT ON observability.job_attempts TO app_observer;
