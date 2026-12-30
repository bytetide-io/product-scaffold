BEGIN;
SET LOCAL ROLE app_owner;
DROP FUNCTION workflow.attach(text, regclass, regclass), workflow.available_events(text, text, text), workflow.active_states(text, text, text),
  workflow.start_item(), workflow.lock_item(), workflow.resolve_event(), workflow.move_item(), workflow.guard_item(), workflow.keep_event();
DROP TABLE workflow.transition, workflow.state, workflow.chart;
DROP SCHEMA workflow;
COMMIT;
