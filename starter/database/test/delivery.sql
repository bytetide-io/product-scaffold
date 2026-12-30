BEGIN;
SELECT plan(13);
SELECT set_config('test.id',id::text,true) FROM app.approval WHERE public_sample;
SELECT set_config('test.key',gen_random_uuid()::text,true);
INSERT INTO app.assignment VALUES (current_setting('test.id')::uuid,'00000000-0000-0000-0000-000000000001','alex');
SET LOCAL ROLE app_member;
SET LOCAL request.jwt.claims = '{"sub":"alex","tenant":"00000000-0000-0000-0000-000000000002"}';
SELECT throws_ok($$SELECT api.review(current_setting('test.id')::uuid,'approve',current_setting('test.key')::uuid)$$,'PT403','review unavailable','api.review refuses a wrong tenant');
SET LOCAL request.jwt.claims = '{"sub":"sam","tenant":"00000000-0000-0000-0000-000000000001"}';
SELECT throws_ok($$SELECT api.review(current_setting('test.id')::uuid,'approve',current_setting('test.key')::uuid)$$,'PT403','review unavailable','api.review refuses a wrong user');
SET LOCAL request.jwt.claims = '{"sub":"alex","tenant":"00000000-0000-0000-0000-000000000001"}';
SELECT is(api.review(current_setting('test.id')::uuid,'approve',current_setting('test.key')::uuid),'approved','assigned reviewer');
SELECT is(api.review(current_setting('test.id')::uuid,'approve',current_setting('test.key')::uuid),'approved','replay');
SELECT throws_ok('SELECT api.claim_delivery()', '42501', 'permission denied for function claim_delivery','api.claim_delivery refuses a reviewer');
SET LOCAL ROLE app_dispatcher;
SELECT is(api.delivery_metrics()->>'pending','1','one job');
SELECT set_config('test.first',api.claim_delivery()::text,true);
SELECT is(api.claim_delivery(),NULL::jsonb,'active lease excludes other workers');
RESET ROLE;
UPDATE app.delivery SET due_at = now() - interval '1 minute';
SET LOCAL ROLE app_dispatcher;
SELECT set_config('test.next',api.claim_delivery()::text,true);
SELECT is(current_setting('test.first')::jsonb->>'id',current_setting('test.next')::jsonb->>'id','stable provider key');
SELECT throws_ok($$SELECT api.finish_delivery((current_setting('test.first')::jsonb->>'id')::uuid,
 (current_setting('test.first')::jsonb->>'lease')::uuid,200)$$,'PT409','expired lease','old worker fenced');
SELECT is(api.finish_delivery((current_setting('test.next')::jsonb->>'id')::uuid,
 (current_setting('test.next')::jsonb->>'lease')::uuid,503),'pending','retry transient error');
SELECT is(api.claim_delivery(),NULL::jsonb,'backoff enforced');
RESET ROLE;
UPDATE app.delivery SET due_at = now() - interval '1 minute';
SET LOCAL ROLE app_dispatcher;
SELECT set_config('test.last',api.claim_delivery()::text,true);
SELECT is(api.finish_delivery((current_setting('test.last')::jsonb->>'id')::uuid,
 (current_setting('test.last')::jsonb->>'lease')::uuid,202),'sent','success');
SELECT is(api.claim_delivery(),NULL::jsonb,'completed job stays closed');
ROLLBACK;
