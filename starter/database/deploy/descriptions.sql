BEGIN;
-- Shown by make explore. PostgREST also publishes the api descriptions, so
-- write those for anyone who may call the API.
COMMENT ON TABLE app.approval IS
  'Something a reviewer must decide on. Its state follows the approval statechart.';
COMMENT ON COLUMN app.approval.public_sample IS
  'Anyone may read this approval without signing in.';
COMMENT ON COLUMN app.approval.state IS
  'Copy of the active state in the statechart engine, kept current by a trigger.';
COMMENT ON TABLE app.approval_receipt IS
  'One row per event a reviewer sent, so a retry returns the first result instead of applying the event twice.';
COMMENT ON TABLE app.assignment IS
  'The one reviewer, within a tenant, who may see and decide an approval.';
COMMENT ON TABLE app.delivery IS
  'Outbox of notifications to send after an approval. The worker leases a job, sends it and reports the outcome.';
COMMENT ON TABLE app.delivery_attempt IS
  'Each try at sending a delivery and how the provider answered.';
COMMENT ON VIEW api.approvals IS
  'Approvals marked as public samples.';
COMMENT ON VIEW api.my_approvals IS
  'Approvals assigned to the signed-in reviewer, with the events they may send now.';
COMMENT ON FUNCTION api.review(uuid, text, uuid) IS
  'Send an event such as approve to an assigned approval. Repeat the request key to retry safely.';
COMMENT ON FUNCTION api.claim_delivery() IS
  'Lease the next notification that is due for one minute.';
COMMENT ON FUNCTION api.finish_delivery(uuid, uuid, integer) IS
  'Report the provider''s answer to a leased notification and decide whether to retry.';
COMMENT ON FUNCTION api.delivery_metrics() IS
  'Counts of notifications by status, with the age of the oldest unsent one.';
COMMENT ON VIEW observability.state_durations IS
  'How long each item spent in each state.';
COMMENT ON VIEW observability.active_machines IS
  'Items that have not reached a final state.';
COMMENT ON VIEW observability.machine_events IS
  'Events sent to each item, without their contents.';
COMMENT ON VIEW observability.deliveries IS
  'Notifications with their status and next due time.';
COMMENT ON VIEW observability.delivery_attempts IS
  'Tries at sending each notification and how they ended.';
COMMENT ON VIEW observability.failed_deliveries IS
  'Notifications that ran out of retries or were refused.';
COMMENT ON VIEW observability.delivery_health IS
  'Queue counters with the number of notifications ready to send.';
COMMIT;
