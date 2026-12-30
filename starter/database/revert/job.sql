BEGIN;
SET LOCAL ROLE app_owner;
-- Never discard queued or historical work during a routine rollback.
LOCK TABLE app.job IN ACCESS EXCLUSIVE MODE;
DO $$ BEGIN
  IF EXISTS (SELECT FROM app.job) THEN
    RAISE EXCEPTION 'preserve job history with a forward change';
  END IF;
END $$;
DROP FUNCTION worker.claim(jsonb), worker.extend(uuid, uuid), worker.finish(uuid, uuid, integer, jsonb),
  worker.metrics(), worker.purge();
DROP VIEW app.job_counters;
DROP TABLE app.job_attempt, app.job, app.job_kind;
REVOKE SELECT ON app.feature FROM app_worker_command;
DROP POLICY feature_worker ON app.feature;
COMMIT;
