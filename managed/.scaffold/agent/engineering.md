# Engineering rules

- Start with the relevant domain's existing commands, schema, statecharts
  and tests. Follow dependencies as needed. Choose your own tools and
  workflow, and resolve routine technical decisions independently.
- If available evidence leaves a decision that materially affects behavior,
  permissions or data integrity unresolved, ask a focused question before
  implementing that part. Never silently invent business rules. Capture
  confirmed behavior in the relevant tests.
- Prefer the simplest change that satisfies the requirement. Reuse existing
  patterns and avoid abstractions or dependencies for hypothetical needs.
- PostgreSQL owns authorization, application rules, and lifecycle transitions.
  Expose reads as security-invoker views and writes as explicit functions in
  the PostgREST `api` schema. Keep tables in private schemas and require
  enabled and forced RLS on every application table.
- Use statecharts for multi-step lifecycles. Test accepted and refused events
  and access as each applicable role. Keep network side effects out of SQL
  transactions. Store outbox entries in the transaction and dispatch after
  commit. Use request keys for retryable events and money movement.
- Add each database change as a deploy, revert, and verify script. Keep merged
  migrations immutable. Make schema changes compatible with the running
  application before deploying new code.
- Go handles external I/O. React renders the product and calls the API. Both
  rely on PostgreSQL for authorization and business decisions.
- Store times as timestamptz. Where money is needed, use integer minor units
  with an explicit currency. Load secrets from the environment or Secret
  Manager and keep them out of the repository and logs.
- Use one issue per PR. Run `make ci` on the proposed commit.
  Have an independent reviewer inspect that commit before merging. Review
  Terraform plans for deletion, replacement, or IAM changes before any apply.

## Improve the scaffold upstream

If an improvement applies to another product using this stack, open a PR
against Product Scaffold first. This includes fixes to shared tooling,
architectural guardrails, agent instructions or hooks, CI, and reusable
infrastructure. Keep product requirements and product-specific fixes in the
product repository.

1. Reproduce and validate the improvement in the scaffold's starter or its
   checks. Explain what adopting projects gain and flag any upgrade steps.
2. After the scaffold PR merges, use a tagged release to prepare a separate
   product upgrade PR. Link the upstream PR and release, review the generated
   diff, and run the product's CI. Each product chooses when to merge it.
3. For an urgent product fix that cannot wait for a release, link an upstream
   PR or issue from the product PR. Replace the temporary fix through the
   normal upgrade once the upstream release is available.
