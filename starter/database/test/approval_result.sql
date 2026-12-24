BEGIN;
SELECT plan(8);

-- Extend the chart only inside this test. A fixed response or a retry that
-- reads the latest state would pass the original one-step example.
INSERT INTO fsm.state(statechart_id, id, name, is_initial, is_final)
SELECT id, 'reviewing', 'reviewing', false, false FROM fsm.statechart WHERE name = 'approval';
INSERT INTO fsm.transition(statechart_id, event, source_state, target_state)
SELECT id, event, source, target FROM fsm.statechart
CROSS JOIN (VALUES ('start_review', 'pending', 'reviewing'),
                   ('approve', 'reviewing', 'approved')) t(event, source, target)
WHERE name = 'approval';

SELECT set_config('sample.id', (SELECT id::text FROM app.approval WHERE public_sample), true) IS NOT NULL;
INSERT INTO app.assignment VALUES (current_setting('sample.id')::uuid, '00000000-0000-0000-0000-000000000001', 'alex');
SELECT set_config('sample.key', gen_random_uuid()::text, true) IS NOT NULL;
SELECT throws_ok(
  $$INSERT INTO app.approval(title, machine_id) SELECT 'duplicate', machine_id FROM app.approval LIMIT 1$$,
  '23505', NULL, 'two approvals cannot share a machine');
SELECT throws_ok(
  $$INSERT INTO app.approval(title, machine_id) VALUES ('missing', -1)$$,
  '23503', NULL, 'an approval requires a real machine');

SET LOCAL ROLE app_member;
SET LOCAL request.jwt.claims = '{"sub":"alex","tenant":"00000000-0000-0000-0000-000000000001"}';
SELECT is(api.review(current_setting('sample.id')::uuid, 'start_review', current_setting('sample.key')::uuid),
          'reviewing', 'the command returns the state reached by the chart');
SELECT throws_ok(
  $$SELECT api.review(current_setting('sample.id')::uuid, 'approve', current_setting('sample.key')::uuid)$$,
  'PT409', 'request key already used for another event', 'another event cannot reuse the key');
SELECT is(api.review(current_setting('sample.id')::uuid, 'approve', gen_random_uuid()),
          'approved', 'a fresh key advances the machine');
SELECT is(api.review(current_setting('sample.id')::uuid, 'start_review', current_setting('sample.key')::uuid),
          'reviewing', 'retry returns the original result after a later event');
SET LOCAL ROLE app_anon;
SELECT results_eq('SELECT state FROM api.approvals', ARRAY['approved'], 'retry leaves current state unchanged');
RESET ROLE;
SELECT is((SELECT count(*) FROM app.approval_receipt WHERE approval_id = current_setting('sample.id')::uuid),
          2::bigint, 'only accepted events have receipts');
SELECT * FROM finish();
ROLLBACK;
