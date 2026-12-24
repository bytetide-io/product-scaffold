BEGIN;
SELECT plan(4);
SELECT set_config('test.id',id::text,true) FROM app.approval WHERE public_sample;
INSERT INTO app.assignment SELECT id, '00000000-0000-0000-0000-000000000001', 'alex' FROM app.approval;
SET LOCAL request.jwt.claims = '{"sub":"alex","tenant":"00000000-0000-0000-0000-000000000001"}';
SAVEPOINT before_approval;
SET LOCAL ROLE app_member;
SELECT api.review(current_setting('test.id')::uuid,'approve',gen_random_uuid());
ROLLBACK TO before_approval;
SELECT is((SELECT count(*) FROM app.delivery),0::bigint,'rollback removes notification too');
SET LOCAL ROLE app_member;
SELECT api.review(current_setting('test.id')::uuid,'approve',gen_random_uuid());
SET LOCAL ROLE app_dispatcher;
SELECT set_config('test.job',api.claim_delivery()::text,true);
SELECT is(api.finish_delivery((current_setting('test.job')::jsonb->>'id')::uuid,
 (current_setting('test.job')::jsonb->>'lease')::uuid,400),'failed','permanent response stops retries');
-- Simulate five workers crashing after claim and before acknowledgment.
RESET ROLE;
SELECT api.review(id,'approve',gen_random_uuid()) FROM app.approval WHERE NOT public_sample;
DO $$
BEGIN
  FOR n IN 1..5 LOOP
    PERFORM api.claim_delivery();
    UPDATE app.delivery SET due_at = now() - interval '1 minute' WHERE status = 'leased';
  END LOOP;
  PERFORM api.claim_delivery();
END;
$$;
SELECT is(api.delivery_metrics()->>'failed','2','final lease expiry moves job to failed');
SELECT is((SELECT count(*) FROM app.delivery_attempt WHERE ended_at IS NOT NULL AND http_status IS NULL),5::bigint,'all five expired attempts are recorded');
SELECT * FROM finish();
ROLLBACK;
