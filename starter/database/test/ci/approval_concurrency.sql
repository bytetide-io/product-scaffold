-- CI only. The winning session commits a change to the private fixture.
BEGIN;
CREATE EXTENSION IF NOT EXISTS dblink;
SELECT plan(5);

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
SELECT is((SELECT count(*) FROM app.approval_receipt WHERE approval_id = current_setting('sample.id')::uuid),
          1::bigint, 'only the winning command writes a receipt');
SELECT is((SELECT count(*) FROM fsm.state_machine_event e JOIN app.approval a
           ON (a.machine_shard, a.machine_id) = (e.shard_id, e.state_machine_id)
           WHERE a.id = current_setting('sample.id')::uuid AND e.name = 'approve'),
          1::bigint, 'only one approve event reaches the engine');
SELECT dblink_disconnect(client) = 'OK' FROM sessions;
SELECT * FROM finish();
ROLLBACK;
