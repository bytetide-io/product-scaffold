BEGIN;
-- The rules every workflow gets from workflow.attach, shown with approvals on a chart
-- that has substates. Copy the approach for your own workflow, not these cases.
SELECT plan(31);
INSERT INTO workflow.chart VALUES ('approval', '10.0.0'), ('approval', '9.0.0');
INSERT INTO workflow.state VALUES
  ('approval', '10.0.0', 'checking', '{review,checking}', true, false),
  ('approval', '10.0.0', 'signing', '{review,signing}', false, false),
  ('approval', '10.0.0', 'approved', '{approved}', false, true),
  ('approval', '9.0.0', 'pending', '{pending}', true, false);
INSERT INTO workflow.transition VALUES
  ('approval', '10.0.0', 'checking', 'pass', '10.0.0', 'signing'),
  ('approval', '10.0.0', 'signing', 'return', '10.0.0', 'checking'),
  ('approval', '10.0.0', 'signing', 'sign', '10.0.0', 'approved');
INSERT INTO app.approval(id, title, state) VALUES
  ('00000000-0000-0000-0000-0000000000a1', 'New', 'approved'),
  ('00000000-0000-0000-0000-0000000000a2', 'Other tenant', NULL);
SELECT results_eq($$SELECT version, state FROM app.approval WHERE title = 'New'$$, $$VALUES ('10.0.0', 'checking')$$,
  'a new item starts at the beginning of the latest version, whatever the insert says');
SELECT results_eq($$SELECT version, state FROM app.approval WHERE public_sample$$, $$VALUES ('1.0.0', 'pending')$$,
  'an existing item keeps its version');
INSERT INTO app.assignment VALUES
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-000000000001', 'alex'),
  ('00000000-0000-0000-0000-0000000000a2', '00000000-0000-0000-0000-000000000002', 'alex');
INSERT INTO app.assignment SELECT id, '00000000-0000-0000-0000-000000000001', 'alex' FROM app.approval WHERE public_sample;

-- Even a command that is written carelessly can only record events the chart accepts,
-- for items its caller can see.
SET LOCAL ROLE app_member_command;
SET LOCAL request.jwt.claims = '{"sub":"alex","tenant":"00000000-0000-0000-0000-000000000001"}';
SELECT throws_ok($$UPDATE app.approval SET state = 'approved'$$,
  '42501', 'permission denied for table approval', 'a command role cannot set the state');
SELECT throws_ok($$INSERT INTO app.approval_event(item_id, request_key, event, to_state)
  VALUES ('00000000-0000-0000-0000-0000000000a1', gen_random_uuid(), 'pass', 'approved')$$,
  '42501', 'permission denied for table approval_event', 'a command role cannot choose where an event leads');
SELECT throws_ok($$INSERT INTO app.approval_event(item_id, request_key, event)
  VALUES ('00000000-0000-0000-0000-0000000000a2', gen_random_uuid(), 'pass')$$,
  'PT403', 'item unavailable', 'an item of another tenant cannot be moved');
SELECT throws_ok($$INSERT INTO app.approval_event(item_id, request_key, event)
  VALUES (gen_random_uuid(), gen_random_uuid(), 'pass')$$,
  'PT403', 'item unavailable', 'a missing item looks the same');
SELECT throws_ok($$INSERT INTO app.approval_event(item_id, request_key, event) SELECT
  '00000000-0000-0000-0000-0000000000a1', gen_random_uuid(), 'pass' FROM generate_series(1, 2)$$,
  'PT409', 'transition refused', 'one statement cannot apply the same step twice');
INSERT INTO app.approval_event(item_id, request_key, event) VALUES
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1', 'pass'),
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b2', 'return'),
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b3', 'pass');
SELECT is((SELECT state FROM app.approval WHERE id = '00000000-0000-0000-0000-0000000000a1'), 'signing',
  'one statement can apply several steps in order');
SELECT is(workflow.active_states('approval', '10.0.0', 'signing'), '{review,signing}', 'a command can ask which states hold');
SELECT is(workflow.active_states('approval', '10.0.0', 'nowhere'), NULL, 'an unknown state holds nothing');
SELECT throws_ok($$INSERT INTO workflow.state VALUES ('approval', '10.0.0', 'x', '{x}', false, false)$$,
  '42501', 'permission denied for table state', 'a command cannot change a chart');
SET LOCAL ROLE app_member;
SELECT is(api.review('00000000-0000-0000-0000-0000000000a1', 'return', '00000000-0000-0000-0000-0000000000b2'), 'checking',
  'a retry returns its own result, not the current state');
SELECT is((SELECT state FROM api.my_approvals WHERE title = 'New'), 'signing', 'a retry changes nothing');
SELECT is((SELECT events FROM api.my_approvals WHERE title = 'New'), '{return,sign}', 'the API offers the events of the current state');

-- The owner cannot step around the history either.
RESET ROLE;
SET LOCAL ROLE app_owner;
SELECT throws_ok($$UPDATE app.approval SET state = 'approved' WHERE title = 'New'$$,
  '55000', 'record an event in app.approval_event to change the state', 'the state cannot change without an event');
SELECT throws_ok($$UPDATE app.approval SET version = '1.0.0', state = 'pending' WHERE title = 'New'$$,
  '55000', NULL, 'nor can the version');
SELECT throws_ok($$UPDATE app.approval_event SET at = now() - interval '1 year'$$,
  '55000', 'the history of an item cannot change', 'the history cannot be edited');
SELECT throws_ok($$DELETE FROM app.approval_event$$,
  '55000', 'the history of an item cannot change', 'or removed');
SELECT throws_ok($$TRUNCATE app.approval_event CASCADE$$,
  '55000', 'the history of an item cannot change', 'or emptied');
SELECT lives_ok($$UPDATE app.approval SET title = 'Renamed' WHERE title = 'New'$$, 'other columns can change');
SELECT throws_ok($$DELETE FROM workflow.transition WHERE (version, event) = ('10.0.0', 'pass')$$,
  '23503', NULL, 'a transition in the history cannot be removed');
SELECT throws_ok($$DELETE FROM workflow.state WHERE (version, state) = ('1.0.0', 'pending')$$,
  '23503', NULL, 'a state in use cannot be removed');
SELECT throws_ok($$INSERT INTO workflow.transition VALUES ('approval', '1.0.0', 'pending', 'jump', '10.0.0', 'signing')$$,
  '23514', NULL, 'an ordinary event cannot lead to another version');

-- Moving items to a new version is one more transition, which only a migration can send.
INSERT INTO workflow.transition VALUES ('approval', '1.0.0', 'pending', 'upgrade.10.0.0', '10.0.0', 'checking');
SELECT is(workflow.available_events('approval', '1.0.0', 'pending'), '{approve}', 'an upgrade is never offered');
SET LOCAL ROLE app_member;
SELECT throws_ok($$SELECT api.review(id, 'upgrade.10.0.0', gen_random_uuid()) FROM api.my_approvals WHERE state = 'pending'$$,
  'PT409', 'transition refused', 'a user cannot upgrade an item');
SET LOCAL ROLE app_owner;
INSERT INTO app.approval_event(item_id, request_key, event)
SELECT id, gen_random_uuid(), 'upgrade.10.0.0' FROM (
  SELECT id FROM app.approval WHERE (version, state) = ('1.0.0', 'pending') FOR UPDATE) running;
SELECT is((SELECT count(*) FROM app.approval WHERE (version, state) = ('10.0.0', 'checking')), 3::bigint,
  'a migration moves every running item');

-- A workflow without its keys is refused when it is created.
CREATE TABLE app.loose (id uuid PRIMARY KEY, version text, state text);
CREATE TABLE app.loose_event (item_id uuid REFERENCES app.loose);
SELECT throws_like($$SELECT workflow.attach('loose', 'app.loose', 'app.loose_event')$$,
  'app.loose needs a foreign key to workflow.state%', 'attach refuses tables without the keys');

-- Forgetting the owner's policy must not record an event that moves nothing.
SAVEPOINT without_policy;
DROP POLICY approval_owner ON app.approval;
CREATE POLICY reader ON app.approval FOR SELECT TO app_member_command USING (true);
SET LOCAL ROLE app_member_command;
SELECT throws_ok($$INSERT INTO app.approval_event(item_id, request_key, event)
  SELECT id, gen_random_uuid(), 'pass' FROM app.approval WHERE state = 'checking' LIMIT 1$$,
  '55000', NULL, 'an item its owner cannot see is not half moved');
ROLLBACK TO without_policy;
RESET ROLE;
DELETE FROM app.assignment WHERE approval_id = '00000000-0000-0000-0000-0000000000a1';
SELECT ok(NOT EXISTS (
  SELECT FROM app.approval_event e JOIN app.approval_event n ON (n.item_id, n.seq) = (e.item_id, e.seq + 1)
  WHERE (n.version, n.from_state) <> (e.to_version, e.to_state)), 'each event starts where the one before it ended');
SELECT ok(NOT EXISTS (
  SELECT FROM app.approval a JOIN LATERAL (SELECT * FROM app.approval_event e WHERE e.item_id = a.id ORDER BY seq DESC LIMIT 1) e ON true
  WHERE (a.version, a.state) <> (e.to_version, e.to_state)), 'every item is where its last event led');
DELETE FROM app.approval WHERE id = '00000000-0000-0000-0000-0000000000a1';
SELECT is_empty($$SELECT FROM app.approval_event WHERE item_id = '00000000-0000-0000-0000-0000000000a1'$$,
  'erasing an item erases its history');
SELECT * FROM finish();
ROLLBACK;
