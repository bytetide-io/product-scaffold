BEGIN;
SELECT plan(12);
SELECT ok(NOT has_schema_privilege('app_anon','observability','USAGE')
      AND NOT has_schema_privilege('app_member','observability','USAGE')
      AND NOT has_schema_privilege('app_dispatcher','observability','USAGE'),
      'no API access to diagnostics');
SELECT ok(NOT pg_has_role('api_authenticator','app_observer','SET'), 'cannot assume observer over HTTP');
SELECT set_config('test.machine',machine_id::text,true),set_config('test.id',id::text,true)
FROM app.approval WHERE public_sample;
INSERT INTO app.assignment VALUES (current_setting('test.id')::uuid,'00000000-0000-0000-0000-000000000001','alex');
SET LOCAL ROLE app_observer;
SELECT throws_ok('SELECT * FROM app.delivery','42501','permission denied for schema app','no raw deliveries');
SELECT throws_ok('SELECT * FROM fsm.state_machine_event','42501','permission denied for schema fsm','no event payloads');
SELECT ok(NOT has_table_privilege('observability.delivery_attempts','UPDATE'),'no write access');
SELECT is((SELECT count(*) FROM observability.active_machines WHERE shard_id=1
  AND machine_id=current_setting('test.machine')::bigint),1::bigint,'pending machine counted');
SET LOCAL ROLE app_member;
SET LOCAL request.jwt.claims = '{"sub":"alex","tenant":"00000000-0000-0000-0000-000000000001"}';
SELECT api.review(current_setting('test.id')::uuid,'approve',gen_random_uuid());
SET LOCAL ROLE app_dispatcher;
SELECT set_config('test.job',api.claim_delivery()::text,true);
SELECT api.finish_delivery((current_setting('test.job')::jsonb->>'id')::uuid,
  (current_setting('test.job')::jsonb->>'lease')::uuid,400);
SET LOCAL ROLE app_observer;
SELECT is((SELECT count(*) FROM observability.active_machines WHERE shard_id=1
  AND machine_id=current_setting('test.machine')::bigint),0::bigint,'terminal machine excluded');
SELECT is((SELECT count(*) FROM observability.state_durations WHERE shard_id=1
  AND machine_id=current_setting('test.machine')::bigint AND seconds >= 0),2::bigint,'both states visible');
SELECT is((SELECT count(*) FROM observability.machine_events WHERE name='approve' AND shard_id=1
  AND machine_id=current_setting('test.machine')::bigint),1::bigint,'event history');
SELECT is((SELECT delivery_id::text FROM observability.failed_deliveries
  WHERE shard_id=1 AND machine_id=current_setting('test.machine')::bigint),
  current_setting('test.job')::jsonb->>'id','stable delivery correlation');
SELECT is((SELECT http_status FROM observability.delivery_attempts
  WHERE delivery_id=(current_setting('test.job')::jsonb->>'id')::uuid),400,'provider failure visible');
SELECT is((SELECT counters->>'failed' FROM observability.delivery_health),'1','failure count');
RESET ROLE;
SELECT * FROM finish();
ROLLBACK;
