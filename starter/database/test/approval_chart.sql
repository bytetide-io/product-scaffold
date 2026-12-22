BEGIN;
SELECT plan(6);
INSERT INTO fsm.statechart(name, version) VALUES ('shipping', fsm.to_semver('1.0.0'));
INSERT INTO fsm.state(statechart_id, id, name, is_initial, is_final)
SELECT id, 'pending', 'pending', true, false FROM fsm.statechart WHERE name = 'shipping';
SET LOCAL ROLE app_owner;
SELECT set_config('sample.shipping', id::text, true) IS NOT NULL
FROM fsm.start_machine_with_latest_statechart('shipping');
SELECT throws_ok(
  $$INSERT INTO app.approval(title, machine_id) VALUES ('wrong chart', current_setting('sample.shipping')::bigint)$$,
  '23503', NULL, 'a shipping machine cannot back a new approval');
SELECT throws_ok(
  $$UPDATE app.approval SET machine_id = current_setting('sample.shipping')::bigint WHERE public_sample$$,
  '23503', NULL, 'an existing approval cannot switch to a shipping machine');
SELECT throws_ok(
  $$UPDATE fsm.state_machine SET statechart_id = (SELECT id FROM fsm.statechart WHERE name = 'shipping')
    WHERE id = (SELECT machine_id FROM app.approval WHERE public_sample) AND shard_id = 1$$,
  '23503', NULL, 'a linked machine cannot change its chart');
SELECT throws_ok(
  $$UPDATE fsm.statechart SET name = 'shipping_v2' WHERE name = 'approval'$$,
  '23503', NULL, 'a linked approval chart cannot be renamed');
SELECT throws_ok(
  $$UPDATE fsm.state_machine_state SET statechart_id = (SELECT id FROM fsm.statechart WHERE name = 'shipping')
    WHERE state_machine_id = (SELECT machine_id FROM app.approval WHERE public_sample) AND shard_id = 1$$,
  '23503', NULL, 'active states cannot come from a different chart');
SELECT lives_ok(
  $$INSERT INTO app.approval(title, machine_id)
    SELECT 'valid', id FROM fsm.start_machine_with_latest_statechart('approval')$$,
  'the original insert contract still accepts approval machines');
RESET ROLE;
SELECT * FROM finish();
ROLLBACK;
