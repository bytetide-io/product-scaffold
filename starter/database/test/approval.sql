BEGIN;
SELECT plan(12);
SELECT set_config('test.id', id::text, true), set_config('test.key', gen_random_uuid()::text, true)
FROM app.approval WHERE public_sample;
INSERT INTO app.assignment VALUES (current_setting('test.id')::uuid, '00000000-0000-0000-0000-000000000001', 'alex');
SET LOCAL ROLE app_anon;
SELECT results_eq('SELECT title FROM api.approvals', ARRAY['Review the project brief'], 'api.approvals hides private approvals');
SELECT throws_ok($$SELECT app.is_assignee(gen_random_uuid(), 'alex')$$,
  '42501', 'permission denied for schema app', 'private helpers are inaccessible');
SELECT throws_ok($$SELECT api.review(current_setting('test.id')::uuid, 'approve', gen_random_uuid())$$,
  '42501', 'permission denied for function review', 'api.review refuses anonymous users');

SET LOCAL ROLE app_member;
SET LOCAL request.jwt.claims = '{"sub":"alex","tenant":"00000000-0000-0000-0000-000000000001"}';
SELECT throws_ok($$SELECT api.review(current_setting('test.id')::uuid, 'reject', gen_random_uuid())$$,
  'PT409', 'transition refused', 'an event the chart does not know is refused');
SELECT throws_ok($$SELECT api.review(current_setting('test.id')::uuid, 'approve', NULL)$$,
  '22004', 'event and request key are required', 'an event needs a request key');
SELECT is(api.review(current_setting('test.id')::uuid, 'approve', current_setting('test.key')::uuid),
  'approved', 'a reviewer can approve');
SELECT is(api.review(current_setting('test.id')::uuid, 'approve', current_setting('test.key')::uuid),
  'approved', 'a retry returns the first result');
SELECT throws_ok($$SELECT api.review(current_setting('test.id')::uuid, 'reject', current_setting('test.key')::uuid)$$,
  'PT409', 'request key already used for another event', 'another event cannot reuse the key');
SELECT throws_ok($$SELECT api.review(current_setting('test.id')::uuid, 'approve', gen_random_uuid())$$,
  'PT409', 'transition refused', 'approved is a final state');
SET LOCAL ROLE app_anon;
SELECT results_eq('SELECT state FROM api.approvals', ARRAY['approved'], 'the API reads the new state');
RESET ROLE;
SELECT results_eq($$SELECT seq, event, from_state, to_state FROM app.approval_event$$,
  $$VALUES (1, 'approve', 'pending', 'approved')$$, 'the history holds the accepted event once');

-- 5,000 other approvals must not slow down a reviewer with one.
INSERT INTO app.approval(title) SELECT 'Approval ' || n FROM generate_series(1, 5000) n;
INSERT INTO app.assignment SELECT id, '00000000-0000-0000-0000-000000000002', 'sam' FROM app.approval WHERE title LIKE 'Approval %';
ANALYZE app.approval, app.assignment;
SET LOCAL ROLE app_member;
CREATE FUNCTION pg_temp.plan() RETURNS SETOF text LANGUAGE plpgsql AS $$
BEGIN RETURN QUERY EXECUTE 'EXPLAIN SELECT * FROM api.my_approvals'; END $$;
SELECT ok(NOT EXISTS (SELECT FROM pg_temp.plan() line WHERE line LIKE '%Seq Scan on approval%'),
  'listing assigned approvals uses an index');
RESET ROLE;
SELECT * FROM finish();
ROLLBACK;
