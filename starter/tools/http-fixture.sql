WITH assignment AS (
  INSERT INTO app.assignment (approval_id, tenant_id, reviewer)
  SELECT id, gen_random_uuid(), 'alex' FROM app.approval WHERE public_sample
  RETURNING approval_id, tenant_id, reviewer
)
SELECT json_build_object('id', approval_id, 'tenant', tenant_id, 'subject', reviewer)
FROM assignment;
