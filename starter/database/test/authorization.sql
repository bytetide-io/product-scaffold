BEGIN;
SELECT plan(16);
SELECT set_config('test.mine', id::text, true) FROM app.approval WHERE public_sample;
SELECT set_config('test.other', id::text, true) FROM app.approval WHERE NOT public_sample;
INSERT INTO app.assignment VALUES
  (current_setting('test.mine')::uuid, '00000000-0000-0000-0000-000000000001', 'alex'),
  (current_setting('test.other')::uuid, '00000000-0000-0000-0000-000000000002', 'alex');

-- Commands that forget to check access, as a hurried change might add them.
CREATE FUNCTION api.careless_list() RETURNS SETOF text LANGUAGE sql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp AS $$ SELECT title FROM app.approval $$;
CREATE FUNCTION api.careless_approve(p uuid[]) RETURNS SETOF text LANGUAGE sql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp AS $$
  SELECT app.transition_approval(id, 'approve', gen_random_uuid()) FROM unnest(p) id $$;
CREATE FUNCTION api.careless_reset() RETURNS void LANGUAGE sql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp AS $$ UPDATE app.approval SET state = 'pending' $$;
CREATE FUNCTION api.careless_engine() RETURNS void LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp AS $$
BEGIN UPDATE fsm.state_machine_state SET state_id = 'pending'; END $$;
ALTER FUNCTION api.careless_list() OWNER TO app_member_command;
ALTER FUNCTION api.careless_approve(uuid[]) OWNER TO app_member_command;
ALTER FUNCTION api.careless_reset() OWNER TO app_member_command;
ALTER FUNCTION api.careless_engine() OWNER TO app_member_command;
GRANT EXECUTE ON FUNCTION api.careless_list(), api.careless_approve(uuid[]),
  api.careless_reset(), api.careless_engine() TO app_member;

SET LOCAL ROLE app_member;
SELECT is_empty('SELECT * FROM api.my_approvals', 'api.my_approvals hides everything without claims');
SELECT throws_ok($$SELECT api.review(current_setting('test.mine')::uuid, 'approve', gen_random_uuid())$$,
  'PT403', 'review unavailable', 'api.review refuses missing claims');
SELECT throws_ok($$SELECT api.finish_delivery(gen_random_uuid(), gen_random_uuid(), 200)$$,
  '42501', 'permission denied for function finish_delivery', 'api.finish_delivery refuses a reviewer');
SELECT throws_ok('SELECT api.delivery_metrics()',
  '42501', 'permission denied for function delivery_metrics', 'api.delivery_metrics refuses a reviewer');
SELECT is_empty('SELECT * FROM api.careless_list()', 'a careless command returns nothing without claims');
SET LOCAL request.jwt.claims = '{"sub":"alex","tenant":"not-a-uuid"}';
SELECT is_empty('SELECT * FROM api.my_approvals', 'a malformed tenant matches nothing');
SET LOCAL request.jwt.claims = '{"sub":"sam","tenant":"00000000-0000-0000-0000-000000000001"}';
SELECT is_empty('SELECT * FROM api.my_approvals', 'another reviewer sees nothing');
SET LOCAL request.jwt.claims = '{"sub":"alex","tenant":"00000000-0000-0000-0000-000000000001"}';
SELECT results_eq('SELECT title, state, events FROM api.my_approvals',
  $$VALUES ('Review the project brief', 'pending', ARRAY['approve'])$$, 'a reviewer sees assigned approvals and allowed events');
SELECT results_eq('SELECT * FROM api.careless_list()', ARRAY['Review the project brief'],
  'a careless command is limited to assigned rows');
SELECT throws_ok($$SELECT api.careless_approve(ARRAY[current_setting('test.other')]::uuid[])$$,
  'PT403', 'review unavailable', 'a careless command cannot approve for another tenant');
SELECT throws_ok('SELECT api.careless_reset()', '42501', 'permission denied for table approval',
  'a careless command cannot write to the table');
SELECT throws_ok('SELECT api.careless_engine()', '42501', 'permission denied for schema fsm',
  'a careless command cannot write to the engine');
SELECT is(api.review(current_setting('test.mine')::uuid, 'approve', gen_random_uuid()), 'approved', 'the assigned reviewer can approve');
SELECT results_eq('SELECT state, events FROM api.my_approvals', $$VALUES ('approved', '{}'::text[])$$,
  'a final approval offers no events');
SET LOCAL ROLE app_dispatcher;
SELECT throws_ok('SELECT * FROM api.my_approvals', '42501', 'permission denied for view my_approvals', 'the dispatcher cannot list approvals');
SET LOCAL ROLE app_anon;
SELECT throws_ok('SELECT * FROM api.my_approvals', '42501', 'permission denied for view my_approvals', 'anonymous users cannot list assignments');
RESET ROLE;
SELECT * FROM finish();
ROLLBACK;
