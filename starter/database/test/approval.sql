BEGIN;
SELECT plan(8);
SELECT set_config('sample.approval', (SELECT id::text FROM api.approvals WHERE title = 'Review the project brief'), true) IS NOT NULL;
SELECT set_config('sample.private', (SELECT id::text FROM app.approval WHERE NOT public_sample), true) IS NOT NULL;
SET LOCAL ROLE app_anon;
SELECT results_eq('SELECT title FROM api.approvals', ARRAY['Review the project brief'], 'anonymous users see only the public fixture');
SELECT throws_ok(
  $$SELECT app.approval_state(current_setting('sample.private')::uuid)$$,
  '42501', 'permission denied for schema app', 'private helpers are inaccessible');
SELECT throws_ok(
  $$SELECT api.approval_event(current_setting('sample.approval')::uuid, 'approve', gen_random_uuid())$$,
  '42501', 'permission denied for function approval_event', 'anonymous users cannot approve');
SET LOCAL ROLE app_reviewer;
SELECT throws_ok(
  $$SELECT api.approval_event(current_setting('sample.approval')::uuid, 'reject', gen_random_uuid())$$,
  'PT409', 'transition refused', 'unknown transition refused');
SELECT is(api.approval_event(current_setting('sample.approval')::uuid, 'approve', '00000000-0000-0000-0000-000000000001'),
          'approved', 'reviewer can approve');
SELECT is(api.approval_event(current_setting('sample.approval')::uuid, 'approve', '00000000-0000-0000-0000-000000000001'),
          'approved', 'a retry returns the first result');
SELECT throws_ok(
  $$SELECT api.approval_event(current_setting('sample.approval')::uuid, 'approve', gen_random_uuid())$$,
  'PT409', 'transition refused', 'approved is a terminal state');
SET LOCAL ROLE app_anon;
SELECT results_eq('SELECT state FROM api.approvals', ARRAY['approved'], 'the API reads the new state');
RESET ROLE;
SELECT * FROM finish();
ROLLBACK;
