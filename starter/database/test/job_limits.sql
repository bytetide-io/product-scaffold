BEGIN;
SELECT plan(21);
SELECT set_config('test.id',id::text,true) FROM app.approval WHERE public_sample;
INSERT INTO app.assignment SELECT id, '00000000-0000-0000-0000-000000000001', 'alex' FROM app.approval;
SET LOCAL request.jwt.claims = '{"sub":"alex","tenant":"00000000-0000-0000-0000-000000000001"}';
SAVEPOINT before_approval;
SELECT api.review(current_setting('test.id')::uuid,'approve',gen_random_uuid());
ROLLBACK TO before_approval;
SELECT is((SELECT count(*) FROM app.job),0::bigint,'rollback removes the job too');
-- A client may reuse a request key for another approval. Both must be announced.
SELECT api.review(id,'approve','00000000-0000-0000-0000-00000000000a') FROM app.approval;
SELECT ok(count(*) >= 2,'one key on two approvals queues both') FROM app.job;
DELETE FROM app.job;

-- Two more kinds, as a product would add them.
INSERT INTO app.feature VALUES ('bulk',true,'Test'),('urgent',true,'Test');
INSERT INTO app.job_kind(kind,slots,max_attempts) VALUES ('bulk',3,2),('urgent',2,5);
SELECT throws_ok($$INSERT INTO app.job(kind) VALUES ('typo')$$,'23503',NULL,'an unknown kind is refused');
INSERT INTO app.job(kind,request_key) VALUES ('bulk','00000000-0000-0000-0000-00000000000b');
SELECT throws_ok($$INSERT INTO app.job(kind,request_key) VALUES ('bulk','00000000-0000-0000-0000-00000000000b')$$,'23505',NULL,'the same work is queued once');
INSERT INTO app.job(kind,due_at) SELECT 'bulk', now() - interval '1 hour' FROM generate_series(1,50);
INSERT INTO app.job(kind) VALUES ('urgent');
INSERT INTO app.job(kind,due_at) VALUES ('urgent', now() + interval '1 day');
CREATE TEMP TABLE claimed AS SELECT * FROM worker.claim('{"bulk":1,"urgent":0}');
SELECT results_eq('SELECT kind, count(*) FROM claimed GROUP BY kind ORDER BY kind',$$VALUES ('bulk',2::bigint),('urgent',1)$$,
  'each kind fills its own free slots, whatever waits in another');
SELECT is_empty($$SELECT * FROM worker.claim('{"urgent":0}')$$,'a job for tomorrow waits');
SELECT ok((worker.metrics()->>'oldest_seconds')::numeric BETWEEN 3599 AND 3700,'the wait counts from when a job was due');

-- One switch pauses one kind.
SELECT is(worker.metrics()->>'paused','false','nothing is paused');
UPDATE app.feature SET enabled = false WHERE name = 'bulk';
SELECT is_empty($$SELECT * FROM worker.claim('{"bulk":0}')$$,'a paused kind hands out nothing');
SELECT is(worker.metrics()->>'paused','true','the metrics say so');
UPDATE app.feature SET enabled = true WHERE name = 'bulk';

-- A permanent answer ends a job, and a job that keeps crashing gives up.
SELECT is(worker.finish(id,lease,400),'failed','permanent response stops retries') FROM claimed WHERE kind = 'urgent';
DELETE FROM app.job WHERE kind = 'bulk';
INSERT INTO app.job(kind) VALUES ('bulk');
DO $$
BEGIN
  FOR n IN 1..3 LOOP
    PERFORM worker.claim('{"bulk":0}');
    UPDATE app.job SET due_at = now() - interval '1 minute' WHERE status = 'leased';
  END LOOP;
END;
$$;
SELECT is((SELECT status || ' ' || attempts FROM app.job WHERE kind = 'bulk'),'failed 2','final lease expiry moves job to failed');
SELECT is((SELECT count(*) FROM app.job_attempt a JOIN app.job j ON j.id = a.job_id
  WHERE j.kind = 'bulk' AND ended_at IS NOT NULL AND status_code IS NULL),2::bigint,'every expired attempt is recorded');
SELECT is(worker.metrics()->>'recently_failed','2','both count as recent failures');
UPDATE app.job SET finished_at = now() - interval '1 hour' WHERE status = 'failed';
SELECT is(worker.metrics()->>'recently_failed','0','an old failure stops alerting');

-- A domain can check a result as it is stored. Refusing it leaves the job unfinished.
CREATE FUNCTION pg_temp.check_result() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF (NEW.result->>'total')::integer < 0 THEN RAISE EXCEPTION 'negative total' USING ERRCODE = '22023'; END IF;
  RETURN NULL;
END;
$$;
CREATE TRIGGER bulk_result AFTER UPDATE ON app.job
FOR EACH ROW WHEN (NEW.kind = 'bulk' AND NEW.status = 'done') EXECUTE FUNCTION pg_temp.check_result();
INSERT INTO app.job(kind) VALUES ('bulk');
TRUNCATE claimed;
INSERT INTO claimed SELECT * FROM worker.claim('{"bulk":0}');
SELECT throws_ok($$SELECT worker.finish(id,lease,200,'{"total":-1}') FROM claimed$$,'22023','negative total','a wrong result is refused');
SELECT is(worker.finish(id,lease,200,'{"total":1}'),'done','a right one is accepted') FROM claimed;

-- Finished jobs leave after their time. Failed ones stay.
SELECT is(worker.purge(),0,'a fresh job stays');
UPDATE app.job SET finished_at = now() - interval '31 days' WHERE finished_at IS NOT NULL;
SELECT is(worker.purge(),1,'an old finished job goes and failed ones stay');

-- A plan made for an empty queue must not read the whole table once a backlog arrives.
DELETE FROM app.job;
ANALYZE app.job, app.job_attempt;
DO $$
BEGIN
  FOR n IN 1..10 LOOP
    PERFORM worker.claim('{"bulk":0,"urgent":0}');
    PERFORM worker.extend(gen_random_uuid(), gen_random_uuid());
    BEGIN PERFORM worker.finish(gen_random_uuid(), gen_random_uuid(), 200); EXCEPTION WHEN SQLSTATE 'PT409' THEN NULL; END;
  END LOOP;
END;
$$;
INSERT INTO app.job(kind) SELECT 'bulk' FROM generate_series(1,5000);
INSERT INTO app.job(kind) VALUES ('urgent');
CREATE TEMP VIEW reads AS SELECT seq_scan, seq_tup_read, idx_tup_fetch FROM pg_stat_xact_user_tables WHERE relid = 'app.job'::regclass;
CREATE TEMP TABLE before AS SELECT * FROM reads;
TRUNCATE claimed;
INSERT INTO claimed SELECT * FROM worker.claim('{"urgent":0}');
SELECT is(worker.extend(id,lease)::text || ' ' || worker.finish(id,lease,200),'true done','the small job runs beside a backlog') FROM claimed;
SELECT ok(r.seq_scan = b.seq_scan AND r.idx_tup_fetch - b.idx_tup_fetch < 100,'and no command reads the backlog') FROM reads r, before b;
SELECT * FROM finish();
ROLLBACK;
