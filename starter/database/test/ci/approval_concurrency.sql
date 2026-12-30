-- CI only. The winning session commits a change to the private fixture.
BEGIN;
CREATE EXTENSION IF NOT EXISTS dblink;
SELECT plan(9);

SELECT set_config('sample.id', (SELECT id::text FROM app.approval WHERE NOT public_sample), true) IS NOT NULL;
SELECT set_config('sample.key', gen_random_uuid()::text, true) IS NOT NULL;
CREATE TEMP TABLE sessions (client text PRIMARY KEY, pid int);
DO $$
DECLARE
  client_name text;
BEGIN
  -- Commit the assignment first so every reviewer session can see it.
  PERFORM dblink_exec('dbname=' || current_database(), format(
    'INSERT INTO app.assignment VALUES (%L, ''00000000-0000-0000-0000-000000000001'', ''alex'')',
    current_setting('sample.id')));
  FOREACH client_name IN ARRAY ARRAY['winner','retry','competing'] LOOP
    PERFORM dblink_connect(client_name, 'dbname=' || current_database());
    PERFORM dblink_exec(client_name, 'SET statement_timeout = ''30s''; SET ROLE app_member');
    PERFORM set_config FROM dblink(client_name, 'SELECT set_config(''request.jwt.claims'', ''{"sub":"alex","tenant":"00000000-0000-0000-0000-000000000001"}'', false)') AS remote(set_config text);
    INSERT INTO sessions SELECT client_name, pid FROM dblink(client_name, 'SELECT pg_backend_pid()') AS remote(pid int);
  END LOOP;
  PERFORM dblink_exec('winner', 'BEGIN');
END;
$$;

SELECT is(result, 'approved', 'the first reviewer approves in an open transaction')
FROM dblink('winner', format('SELECT api.review(%L, ''approve'', %L)',
  current_setting('sample.id'), current_setting('sample.key'))) AS remote(result text);

-- Wait for both calls to block on the uncommitted winner, rather than
-- relying on a sleep to guess whether another session has started.
DO $$
DECLARE
  deadline timestamptz := clock_timestamp() + interval '10 seconds';
BEGIN
  PERFORM dblink_send_query('retry', format('SELECT api.review(%L, ''approve'', %L)',
    current_setting('sample.id'), current_setting('sample.key')));
  PERFORM dblink_send_query('competing', format('SELECT api.review(%L, ''approve'', gen_random_uuid())',
    current_setting('sample.id')));
  WHILE EXISTS (SELECT FROM sessions WHERE client <> 'winner' AND cardinality(pg_blocking_pids(pid)) = 0) LOOP
    IF clock_timestamp() >= deadline THEN
      RAISE EXCEPTION 'concurrent requests did not both wait for the approval lock';
    END IF;
    PERFORM pg_sleep(0.01);
  END LOOP;
  PERFORM dblink_exec('winner', 'COMMIT');
END;
$$;
SELECT is(result, 'approved', 'a concurrent retry receives the recorded result')
FROM dblink_get_result('retry') AS remote(result text);
SELECT throws_ok(
  $$SELECT * FROM dblink_get_result('competing') AS remote(result text)$$,
  'PT409', 'transition refused', 'a concurrent fresh key cannot approve twice');
SELECT results_eq($$SELECT seq, event FROM app.approval_event WHERE item_id = current_setting('sample.id')::uuid$$,
  $$VALUES (1, 'approve')$$, 'only the winning event is recorded');

-- A migration moves running items while a reviewer finishes one of them.
DO $$
DECLARE
  busy text;
  deadline timestamptz := clock_timestamp() + interval '10 seconds';
BEGIN
  PERFORM dblink_exec('winner', 'RESET ROLE');
  PERFORM dblink_connect('upgrade', 'dbname=' || current_database());
  INSERT INTO sessions SELECT 'upgrade', pid FROM dblink('upgrade', 'SELECT pg_backend_pid()') AS remote(pid int);
  SELECT id INTO busy FROM dblink('winner', 'INSERT INTO app.approval(title) VALUES (''Busy during an upgrade'') RETURNING id::text') AS r(id text);
  PERFORM set_config('sample.busy', busy, true);
  PERFORM dblink_exec('winner', 'INSERT INTO app.approval(title) VALUES (''Quiet during an upgrade'')');
  PERFORM dblink_exec('winner', 'INSERT INTO workflow.chart VALUES (''approval'', ''900.0.0'')');
  PERFORM dblink_exec('winner', 'INSERT INTO workflow.state VALUES (''approval'', ''900.0.0'', ''pending'', ''{pending}'', true, false)');
  PERFORM dblink_exec('winner', 'INSERT INTO workflow.transition VALUES (''approval'', ''1.0.0'', ''pending'', ''upgrade.900.0.0'', ''900.0.0'', ''pending'')');
  PERFORM dblink_exec('winner', 'BEGIN');
  PERFORM dblink_exec('winner', format('INSERT INTO app.approval_event(item_id, request_key, event) VALUES (%L, gen_random_uuid(), ''approve'')', busy));
  PERFORM dblink_send_query('upgrade', 'INSERT INTO app.approval_event(item_id, request_key, event)
    SELECT id, gen_random_uuid(), ''upgrade.900.0.0'' FROM (
      SELECT id FROM app.approval WHERE (version, state) = (''1.0.0'', ''pending'')
        AND title LIKE ''% during an upgrade'' FOR UPDATE) running');
  WHILE cardinality(pg_blocking_pids((SELECT pid FROM sessions WHERE client = 'upgrade'))) = 0 LOOP
    IF clock_timestamp() >= deadline THEN RAISE EXCEPTION 'the upgrade did not wait'; END IF;
    PERFORM pg_sleep(0.01);
  END LOOP;
  PERFORM dblink_exec('winner', 'COMMIT');
END;
$$;
SELECT * FROM dblink_get_result('upgrade') AS remote(status text);
SELECT is((SELECT version || ' ' || state FROM app.approval WHERE id = current_setting('sample.busy')::uuid), '1.0.0 approved',
  'an upgrade leaves out an item that was finished meanwhile');
SELECT is((SELECT version FROM app.approval WHERE title = 'Quiet during an upgrade'), '900.0.0', 'and still moves the others');

-- Two reviewers finish the last two parallel parts at the same moment.
DO $$
DECLARE
  item text;
  deadline timestamptz := clock_timestamp() + interval '10 seconds';
BEGIN
  PERFORM dblink_exec('winner', $chart$
    INSERT INTO workflow.chart VALUES ('approval', '901.0.0');
    INSERT INTO workflow.state VALUES
      ('approval', '901.0.0', 'legal_open+finance_open', '{checks,legal,legal_open,finance,finance_open}', true, false),
      ('approval', '901.0.0', 'legal_open+finance_done', '{checks,legal,legal_open,finance,finance_done}', false, false),
      ('approval', '901.0.0', 'legal_done+finance_open', '{checks,legal,legal_done,finance,finance_open}', false, false),
      ('approval', '901.0.0', 'approved', '{approved}', false, true);
    INSERT INTO workflow.transition VALUES
      ('approval', '901.0.0', 'legal_open+finance_open', 'legal_pass', '901.0.0', 'legal_done+finance_open'),
      ('approval', '901.0.0', 'legal_open+finance_open', 'finance_pass', '901.0.0', 'legal_open+finance_done'),
      ('approval', '901.0.0', 'legal_done+finance_open', 'finance_pass', '901.0.0', 'approved'),
      ('approval', '901.0.0', 'legal_open+finance_done', 'legal_pass', '901.0.0', 'approved')$chart$);
  SELECT id INTO item FROM dblink('winner', 'INSERT INTO app.approval(title) VALUES (''Parallel during an upgrade'') RETURNING id::text') AS r(id text);
  PERFORM set_config('sample.parallel', item, true);
  PERFORM dblink_exec('winner', 'BEGIN');
  PERFORM dblink_exec('winner', format('INSERT INTO app.approval_event(item_id, request_key, event) VALUES (%L, gen_random_uuid(), ''legal_pass'')', item));
  PERFORM * FROM dblink_get_result('upgrade') AS remote(status text);
  PERFORM dblink_send_query('upgrade', format('INSERT INTO app.approval_event(item_id, request_key, event) VALUES (%L, gen_random_uuid(), ''finance_pass'')', item));
  WHILE cardinality(pg_blocking_pids((SELECT pid FROM sessions WHERE client = 'upgrade'))) = 0 LOOP
    IF clock_timestamp() >= deadline THEN RAISE EXCEPTION 'the second part did not wait'; END IF;
    PERFORM pg_sleep(0.01);
  END LOOP;
  PERFORM dblink_exec('winner', 'COMMIT');
END;
$$;
SELECT is(status, 'INSERT 0 1', 'the second of two parallel parts is accepted too')
FROM dblink_get_result('upgrade') AS remote(status text);
SELECT results_eq($$SELECT seq, event, to_state FROM app.approval_event WHERE item_id = current_setting('sample.parallel')::uuid ORDER BY seq$$,
  $$VALUES (1, 'legal_pass', 'legal_done+finance_open'), (2, 'finance_pass', 'approved')$$, 'both parts count and the item finishes');
SELECT is((SELECT count(*) FROM app.delivery WHERE approval_id = current_setting('sample.parallel')::uuid), 1::bigint,
  'finishing in parallel queues one notification');
-- The API tests that follow expect the chart and the queue as they were.
SELECT dblink_exec('winner', command) IS NOT NULL FROM unnest(ARRAY[
  format('DELETE FROM app.delivery WHERE approval_id IN (%L, %L)', current_setting('sample.busy'), current_setting('sample.parallel')),
  'DELETE FROM app.approval WHERE title LIKE ''% during an upgrade''',
  'DELETE FROM workflow.transition WHERE to_version IN (''900.0.0'', ''901.0.0'')',
  'DELETE FROM workflow.state WHERE version IN (''900.0.0'', ''901.0.0'')',
  'DELETE FROM workflow.chart WHERE version IN (''900.0.0'', ''901.0.0'')']) command;
SELECT dblink_disconnect(client) = 'OK' FROM sessions;
SELECT * FROM finish();
ROLLBACK;
