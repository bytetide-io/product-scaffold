-- The worker logs these totals every minute and the alerts in Terraform read the log.
-- "failed" counts every failure ever, so alerts use "recently_failed".
CREATE VIEW app.delivery_counters AS
SELECT count(*) FILTER (WHERE status = 'pending') AS pending,
  count(*) FILTER (WHERE status = 'pending' AND due_at <= statement_timestamp()) AS ready,
  count(*) FILTER (WHERE status = 'leased') AS leased,
  count(*) FILTER (WHERE status = 'leased' AND due_at <= statement_timestamp()) AS expired,
  count(*) FILTER (WHERE status = 'failed') AS failed,
  count(*) FILTER (WHERE status = 'sent') AS sent,
  coalesce(sum(greatest(attempts - 1, 0)), 0) AS retries,
  coalesce(extract(epoch FROM statement_timestamp() - min(created_at)
    FILTER (WHERE status IN ('pending','leased'))), 0) AS oldest_seconds,
  (SELECT count(DISTINCT d.id) FROM app.delivery_attempt a JOIN app.delivery d ON d.id = a.delivery_id
    WHERE a.ended_at > statement_timestamp() - interval '15 minutes' AND d.status = 'failed') AS recently_failed,
  NOT EXISTS (SELECT FROM app.feature WHERE name = 'deliveries' AND enabled) AS paused
FROM app.delivery;
COMMENT ON VIEW app.delivery_counters IS
  'Queue totals for the worker and operators. Owner rights reviewed: it returns totals only.';
GRANT SELECT ON app.delivery_counters TO app_dispatcher_command;
