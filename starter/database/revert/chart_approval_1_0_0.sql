-- Generated from charts/approval-1.0.0.scxml
BEGIN;
SET LOCAL ROLE app_owner;
-- Foreign keys refuse this while an item, its history or an upgrade uses the version.
DELETE FROM workflow.transition WHERE (workflow, version) = ('approval', '1.0.0') AND to_version = version;
DELETE FROM workflow.state WHERE (workflow, version) = ('approval', '1.0.0');
DELETE FROM workflow.chart WHERE (workflow, version) = ('approval', '1.0.0');
COMMIT;
