BEGIN;
SELECT plan(3);
SELECT set_config('test.id', id::text, true), set_config('test.machine', machine_id::text, true)
FROM app.approval WHERE public_sample;
SELECT is((SELECT state FROM app.approval WHERE public_sample), 'pending', 'a new approval copies the engine state');
UPDATE app.approval SET state = 'approved' WHERE public_sample;
SELECT is((SELECT state FROM app.approval WHERE public_sample), 'pending', 'the copy cannot be set by hand');
SELECT fsm.notify_state_machine(machine_id => current_setting('test.machine')::bigint, event_name => 'approve');
SELECT is((SELECT state FROM app.approval WHERE public_sample), 'approved', 'every engine transition updates the copy');
SELECT * FROM finish();
ROLLBACK;
