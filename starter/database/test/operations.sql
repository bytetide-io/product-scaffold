BEGIN;
SELECT plan(9);
INSERT INTO app.assignment SELECT id, '00000000-0000-0000-0000-000000000001', 'alex' FROM app.approval;
SET LOCAL request.jwt.claims = '{"sub":"alex","tenant":"00000000-0000-0000-0000-000000000001"}';
SELECT api.review(id,'approve',gen_random_uuid()) FROM app.approval;
SELECT ok(count(*) >= 2, 'the sample queues at least two notifications') FROM app.delivery;

-- The first job in line crashed its worker five times. Others must not wait for it.
SELECT set_config('test.stuck',id::text,true) FROM app.delivery ORDER BY id LIMIT 1;
UPDATE app.delivery SET status = 'leased', lease = gen_random_uuid(), attempts = 5, due_at = now() - interval '1 hour'
WHERE id = current_setting('test.stuck')::uuid;
INSERT INTO app.delivery_attempt(delivery_id,token)
SELECT id, lease FROM app.delivery WHERE id = current_setting('test.stuck')::uuid;

UPDATE app.feature SET enabled = false WHERE name = 'deliveries';
SET LOCAL ROLE app_dispatcher;
SELECT is(api.claim_delivery(), NULL::jsonb, 'a paused queue hands out nothing');
SELECT is(api.delivery_metrics()->>'paused', 'true', 'the metrics say it is paused');
SELECT throws_ok('UPDATE app.feature SET enabled = true', '42501', 'permission denied for schema app', 'the worker cannot turn it on');
RESET ROLE;
DELETE FROM app.feature WHERE name = 'deliveries';
SET LOCAL ROLE app_dispatcher;
SELECT is(api.claim_delivery(), NULL::jsonb, 'a missing switch counts as off');
RESET ROLE;
INSERT INTO app.feature VALUES ('deliveries', true, 'Test');

SET LOCAL ROLE app_dispatcher;
SELECT isnt(api.claim_delivery()->>'id', current_setting('test.stuck'), 'one call skips an exhausted job and claims the next');
SELECT is(api.delivery_metrics()->>'recently_failed', '1', 'the exhausted job counts as a recent failure');
RESET ROLE;
SELECT is(status, 'failed', 'the exhausted job is closed') FROM app.delivery WHERE id = current_setting('test.stuck')::uuid;
UPDATE app.delivery_attempt SET ended_at = now() - interval '1 hour' WHERE ended_at IS NOT NULL;
SELECT is(api.delivery_metrics()->>'recently_failed', '0', 'an old failure stops alerting');
SELECT * FROM finish();
ROLLBACK;
