BEGIN;
SELECT plan(12);
SELECT ok(NOT has_schema_privilege('app_anon','observability','USAGE')
      AND NOT has_schema_privilege('app_member','observability','USAGE')
      AND NOT has_schema_privilege('app_dispatcher','observability','USAGE'),
      'no API access to diagnostics');
SELECT ok(NOT pg_has_role('api_authenticator','app_observer','SET'), 'cannot assume observer over HTTP');
SELECT set_config('test.id',id::text,true) FROM app.approval WHERE public_sample;
INSERT INTO app.assignment VALUES (current_setting('test.id')::uuid,'00000000-0000-0000-0000-000000000001','alex');
SET LOCAL ROLE app_observer;
SELECT throws_ok('SELECT * FROM app.approval_event','42501','permission denied for schema app','no request keys');
SELECT is_empty($$SELECT c.relname, a.attname FROM pg_class c JOIN pg_attribute a ON a.attrelid = c.oid
  WHERE c.relnamespace = 'observability'::regnamespace
    AND a.attname IN ('title','request_key','lease','token','tenant_id','reviewer')$$, 'no customer data or secrets in the views');
SELECT ok(NOT has_table_privilege('observability.delivery_attempts','UPDATE'),'no write access');
SELECT is((SELECT state FROM observability.active_items WHERE item_id=current_setting('test.id')::uuid),'pending','pending item counted');
SET LOCAL ROLE app_member;
SET LOCAL request.jwt.claims = '{"sub":"alex","tenant":"00000000-0000-0000-0000-000000000001"}';
SELECT api.review(current_setting('test.id')::uuid,'approve',gen_random_uuid());
SET LOCAL ROLE app_dispatcher;
SELECT set_config('test.job',api.claim_delivery()::text,true);
SELECT api.finish_delivery((current_setting('test.job')::jsonb->>'id')::uuid,
  (current_setting('test.job')::jsonb->>'lease')::uuid,400);
SET LOCAL ROLE app_observer;
SELECT is_empty($$SELECT FROM observability.active_items WHERE item_id=current_setting('test.id')::uuid$$,'finished item excluded');
SELECT results_eq($$SELECT state, exited_at IS NULL FROM observability.state_durations
  WHERE item_id=current_setting('test.id')::uuid AND seconds >= 0 ORDER BY entered_at$$,
  $$VALUES ('pending', false), ('approved', true)$$,'both visits visible');
SELECT results_eq($$SELECT event, to_state FROM observability.item_events WHERE item_id=current_setting('test.id')::uuid$$,
  $$VALUES ('approve', 'approved')$$,'event history');
SELECT is((SELECT delivery_id::text FROM observability.failed_deliveries WHERE item_id=current_setting('test.id')::uuid),
  current_setting('test.job')::jsonb->>'id','stable delivery correlation');
SELECT is((SELECT http_status FROM observability.delivery_attempts
  WHERE delivery_id=(current_setting('test.job')::jsonb->>'id')::uuid),400,'provider failure visible');
SELECT is((SELECT failed FROM observability.delivery_health),1::bigint,'failure count');
RESET ROLE;
SELECT * FROM finish();
ROLLBACK;
