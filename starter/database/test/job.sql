BEGIN;
SELECT plan(26);
SELECT set_config('test.id',id::text,true) FROM app.approval WHERE public_sample;
SELECT set_config('test.key',gen_random_uuid()::text,true);
INSERT INTO app.assignment VALUES (current_setting('test.id')::uuid,'00000000-0000-0000-0000-000000000001','alex');
CREATE TEMP TABLE claimed AS SELECT * FROM worker.claim('{}');
GRANT ALL ON claimed TO app_worker;

SET LOCAL ROLE app_member;
SET LOCAL request.jwt.claims = '{"sub":"alex","tenant":"00000000-0000-0000-0000-000000000002"}';
SELECT throws_ok($$SELECT api.review(current_setting('test.id')::uuid,'approve',current_setting('test.key')::uuid)$$,'PT403','item unavailable','api.review refuses a wrong tenant');
SET LOCAL request.jwt.claims = '{"sub":"sam","tenant":"00000000-0000-0000-0000-000000000001"}';
SELECT throws_ok($$SELECT api.review(current_setting('test.id')::uuid,'approve',current_setting('test.key')::uuid)$$,'PT403','item unavailable','api.review refuses a wrong user');
SET LOCAL request.jwt.claims = '{"sub":"alex","tenant":"00000000-0000-0000-0000-000000000001"}';
SELECT is(api.review(current_setting('test.id')::uuid,'approve',current_setting('test.key')::uuid),'approved','assigned reviewer');
SELECT is(api.review(current_setting('test.id')::uuid,'approve',current_setting('test.key')::uuid),'approved','replay');
SELECT throws_ok('SELECT worker.metrics()','42501','permission denied for schema worker','a reviewer cannot reach the worker commands');

-- The worker's login can call its commands and touch nothing else.
SET LOCAL ROLE app_worker;
SELECT throws_ok('SELECT * FROM app.job','42501','permission denied for schema app','the worker cannot read the queue table');
SELECT throws_ok('SELECT * FROM api.my_approvals','42501','permission denied for schema api','the worker cannot list approvals');
RESET ROLE;
SELECT is_empty($$SELECT c.oid::regclass FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
  WHERE n.nspname IN ('app','api','workflow','observability') AND c.relkind IN ('r','p','v')
    AND has_any_column_privilege('app_worker', c.oid, 'SELECT, INSERT, UPDATE')$$, 'the worker holds no table grants');
SELECT ok(NOT pg_has_role('api_authenticator','app_worker','SET'),'nobody becomes the worker over HTTP');

SET LOCAL ROLE app_worker;
SELECT is(worker.metrics()->>'pending','1','one job');
SELECT is_empty($$SELECT * FROM worker.claim('{"unknown":0}')$$,'a kind nobody defined has no jobs');
SELECT is_empty($$SELECT * FROM worker.claim('{"approval_notification":10}')$$,'no free slot, no job');
INSERT INTO claimed SELECT * FROM worker.claim('{"approval_notification":0}');
SELECT results_eq('SELECT kind, item_id::text, attempt, lease_seconds FROM claimed',
  $$VALUES ('approval_notification', current_setting('test.id'), 1, 30)$$,'the job names its item');
SELECT is_empty($$SELECT * FROM worker.claim('{"approval_notification":0}')$$,'active lease excludes other workers');
SELECT ok(worker.extend(id,lease),'a running job renews its lease') FROM claimed;
SELECT ok(NOT worker.extend(id,gen_random_uuid()),'only the lease holder can') FROM claimed;
RESET ROLE;
UPDATE app.job_attempt SET started_at = now() - interval '11 minutes';
SET LOCAL ROLE app_worker;
SELECT ok(NOT worker.extend(id,lease),'a job past its time limit is told to stop') FROM claimed;
RESET ROLE;

-- The worker died. Another one takes over and the first can no longer report.
UPDATE app.job SET due_at = now() - interval '1 minute';
SET LOCAL ROLE app_worker;
INSERT INTO claimed SELECT * FROM worker.claim('{"approval_notification":0}');
SELECT is((SELECT count(DISTINCT id) FROM claimed),1::bigint,'stable provider key');
SELECT throws_ok($$SELECT worker.finish(id,lease,200) FROM claimed WHERE attempt = 1$$,'PT409','expired lease','old worker fenced');
SELECT is(worker.finish(id,lease,503),'pending','retry transient error') FROM claimed WHERE attempt = 2;
SELECT is_empty($$SELECT * FROM worker.claim('{"approval_notification":0}')$$,'backoff enforced');
RESET ROLE;
UPDATE app.job SET due_at = now() - interval '1 minute';
SET LOCAL ROLE app_worker;
INSERT INTO claimed SELECT * FROM worker.claim('{"approval_notification":0}');
SELECT is(worker.finish(id,lease,202,'{"receipt":7}'),'done','success') FROM claimed WHERE attempt = 3;
SELECT is_empty($$SELECT * FROM worker.claim('{"approval_notification":0}')$$,'completed job stays closed');
RESET ROLE;
SELECT results_eq('SELECT attempt, status_code FROM app.job_attempt ORDER BY attempt','VALUES (1,NULL),(2,503),(3,202)','every attempt is recorded');
SELECT is(result,'{"receipt":7}','the result is stored') FROM app.job;
SELECT is(worker.metrics()->>'pending','0','nothing is left');
SELECT * FROM finish();
ROLLBACK;
