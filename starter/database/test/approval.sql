BEGIN;
SELECT plan(8);
INSERT INTO app.assignment SELECT id, '00000000-0000-0000-0000-000000000001', 'alex' FROM app.approval WHERE public_sample;
SELECT set_config('sample.approval', (SELECT id::text FROM api.approvals WHERE title = 'Review the project brief'), true) IS NOT NULL;
SELECT set_config('sample.private', (SELECT id::text FROM app.approval WHERE NOT public_sample), true) IS NOT NULL;
SET LOCAL ROLE app_anon;
SELECT results_eq('SELECT title FROM api.approvals', ARRAY['Review the project brief'], 'anonymous users see only the public fixture');
SELECT throws_ok(
  $$SELECT app.approval_machine_state(1, 1)$$,
  '42501', 'permission denied for schema app', 'private helpers are inaccessible');
SELECT throws_ok(
  $$SELECT api.review(current_setting('sample.approval')::uuid, 'approve', gen_random_uuid())$$,
  '42501', 'permission denied for function review', 'anonymous users cannot approve');
SET LOCAL ROLE app_member;
SET LOCAL request.jwt.claims = '{"sub":"alex","tenant":"00000000-0000-0000-0000-000000000001"}';
SELECT throws_ok(
  $$SELECT api.review(current_setting('sample.approval')::uuid, 'reject', gen_random_uuid())$$,
  'PT409', 'transition refused', 'unknown transition refused');
SELECT is(api.review(current_setting('sample.approval')::uuid, 'approve', '00000000-0000-0000-0000-000000000001'),
          'approved', 'reviewer can approve');
SELECT is(api.review(current_setting('sample.approval')::uuid, 'approve', '00000000-0000-0000-0000-000000000001'),
          'approved', 'a retry returns the first result');
SELECT throws_ok(
  $$SELECT api.review(current_setting('sample.approval')::uuid, 'approve', gen_random_uuid())$$,
  'PT409', 'transition refused', 'approved is a terminal state');
SET LOCAL ROLE app_anon;
SELECT results_eq('SELECT state FROM api.approvals', ARRAY['approved'], 'the API reads the new state');
RESET ROLE;
SELECT * FROM finish();
ROLLBACK;
