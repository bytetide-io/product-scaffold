BEGIN;
SELECT plan(15);
-- A review has its own steps. Withdrawing works from every step.
INSERT INTO fsm.statechart(name, version) VALUES ('approval', fsm.to_semver('99.0.0'));
SELECT set_config('test.chart', id::text, true) FROM fsm.statechart
WHERE name = 'approval' AND version = fsm.to_semver('99.0.0');
INSERT INTO fsm.state(statechart_id, id, name, is_initial, is_final)
SELECT current_setting('test.chart')::bigint, s.id, s.id, i, f
FROM (VALUES ('review', true, false), ('approved', false, true), ('withdrawn', false, true)) s(id, i, f);
INSERT INTO fsm.state(statechart_id, id, name, is_initial, is_final, parent_id)
SELECT current_setting('test.chart')::bigint, s.id, s.id, i, f, 'review'
FROM (VALUES ('checking', true, false), ('signing', false, false), ('signed', false, true)) s(id, i, f);
INSERT INTO fsm.transition(statechart_id, source_state, event, target_state)
SELECT current_setting('test.chart')::bigint, t.* FROM (VALUES
  ('review', 'withdraw', 'withdrawn'), ('review', 'done.state.review', 'approved'),
  ('checking', 'pass', 'signing'), ('signing', 'return', 'checking'), ('signing', 'sign', 'signed')) t;

INSERT INTO app.approval(title, machine_id)
SELECT title, (fsm.start_machine_with_latest_statechart('approval')).id FROM (VALUES ('Finish'), ('Withdraw')) t(title);
SELECT set_config('test.' || lower(title), id::text, true) FROM app.approval WHERE statechart_id = current_setting('test.chart')::bigint;
INSERT INTO app.assignment SELECT id, '00000000-0000-0000-0000-000000000001', 'alex'
FROM app.approval WHERE statechart_id = current_setting('test.chart')::bigint;
SELECT is((SELECT state FROM app.approval WHERE title = 'Finish'), 'checking', 'a new item starts in the first substate');

SET LOCAL ROLE app_member;
SET LOCAL request.jwt.claims = '{"sub":"alex","tenant":"00000000-0000-0000-0000-000000000001"}';
SELECT results_eq($$SELECT events FROM api.my_approvals WHERE title = 'Finish'$$, $$VALUES (ARRAY['pass','withdraw'])$$,
  'an item offers its own events and those of the state around it, but no done event');
SELECT throws_ok($$SELECT api.review(current_setting('test.finish')::uuid, 'done.state.review', gen_random_uuid())$$,
  '23514', NULL, 'a caller cannot declare the review finished');
SELECT is((SELECT state FROM api.my_approvals WHERE title = 'Finish'), 'checking', 'and the attempt changes nothing');
SELECT throws_ok($$SELECT api.review(current_setting('test.finish')::uuid, 'sign', gen_random_uuid())$$,
  'PT409', 'transition refused', 'an event of another substate is refused');
SELECT is(api.review(current_setting('test.finish')::uuid, 'pass', gen_random_uuid()), 'signing', 'an event moves between substates');
SELECT is(api.review(current_setting('test.finish')::uuid, 'return', gen_random_uuid()), 'checking', 'an event can go back a step');
SELECT is(api.review(current_setting('test.finish')::uuid, 'pass', gen_random_uuid()), 'signing', 'a step can be repeated');
SELECT is(api.review(current_setting('test.finish')::uuid, 'sign', '00000000-0000-0000-0000-000000000009'), 'approved',
  'the last substep finishes the state around it');
SELECT is(api.review(current_setting('test.finish')::uuid, 'sign', '00000000-0000-0000-0000-000000000009'), 'approved',
  'a retry returns the first result');
SELECT throws_ok($$SELECT api.review(current_setting('test.finish')::uuid, 'withdraw', gen_random_uuid())$$,
  'PT409', 'transition refused', 'a finished item refuses the events of the state it left');
SELECT is(api.review(current_setting('test.withdraw')::uuid, 'withdraw', gen_random_uuid()), 'withdrawn',
  'an event of the outer state leaves from inside a substate');
RESET ROLE;
SELECT is((SELECT count(*) FROM fsm.state_machine_state s JOIN app.approval a ON a.machine_id = s.state_machine_id
  WHERE a.title IN ('Finish', 'Withdraw') AND s.exited_at IS NULL), 2::bigint, 'leaving a state also leaves its substates');
SELECT results_eq($$SELECT title, state FROM app.approval WHERE title IN ('Finish', 'Withdraw') ORDER BY title$$,
  $$VALUES ('Finish', 'approved'), ('Withdraw', 'withdrawn')$$, 'the stored state follows every step');
SELECT results_eq($$SELECT a.title, count(d.id) FROM app.approval a LEFT JOIN app.delivery d ON d.approval_id = a.id
  WHERE a.title IN ('Finish', 'Withdraw') GROUP BY a.title ORDER BY a.title$$,
  $$VALUES ('Finish', 1::bigint), ('Withdraw', 0::bigint)$$, 'reaching approved queues one notification, whatever the last event was');
SELECT * FROM finish();
ROLLBACK;
