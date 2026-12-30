-- The worker logs these totals every minute and the alerts in Terraform read the log.
-- They leave out finished jobs, so they stay fast. "failed" counts every failure
-- ever, so alerts use "recently_failed".
CREATE VIEW app.job_counters AS
SELECT open.*, failed.*, EXISTS (
    SELECT FROM app.job_kind k JOIN app.feature f ON f.name = k.kind WHERE NOT f.enabled) AS paused
FROM (
  SELECT count(*) FILTER (WHERE status = 'pending') AS pending,
    count(*) FILTER (WHERE status = 'pending' AND due_at <= statement_timestamp()) AS ready,
    count(*) FILTER (WHERE status = 'leased') AS leased,
    count(*) FILTER (WHERE status = 'leased' AND due_at <= statement_timestamp()) AS expired,
    greatest(coalesce(extract(epoch FROM statement_timestamp() - min(due_at)), 0), 0) AS oldest_seconds
  FROM app.job WHERE status IN ('pending','leased')
) open CROSS JOIN (
  SELECT count(*) AS failed,
    count(*) FILTER (WHERE finished_at > statement_timestamp() - interval '15 minutes') AS recently_failed
  FROM app.job WHERE status = 'failed'
) failed;
COMMENT ON VIEW app.job_counters IS
  'Queue totals for the worker and operators. Owner rights reviewed: it returns totals only.';
GRANT SELECT ON app.job_counters TO app_worker_command;
