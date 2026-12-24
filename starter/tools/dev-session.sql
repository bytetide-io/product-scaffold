-- Local development only. Give a sample reviewer one new approval to decide.
BEGIN;
SET LOCAL ROLE app_owner;
WITH approval AS (
  INSERT INTO app.approval (title, machine_id)
  SELECT 'Local approval ' || to_char(now(), 'HH24:MI:SS'), id
  FROM fsm.start_machine_with_latest_statechart('approval')
  RETURNING id
), assignment AS (
  INSERT INTO app.assignment (approval_id, tenant_id, reviewer)
  SELECT id, '00000000-0000-0000-0000-000000000001', 'local-reviewer' FROM approval
  RETURNING tenant_id, reviewer
)
SELECT json_build_object('tenant', tenant_id, 'sub', reviewer) FROM assignment;
COMMIT;
