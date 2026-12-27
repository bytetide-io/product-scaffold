# Frontend rules

These load when you work in `web/`. `make web-check` enforces most of them and
its messages say how to fix each problem, so run it early instead of memorizing
them. The approvals feature shows every pattern in use.

## Where code goes

```
web/src/app/              startup, page composition, translations setup
web/src/features/<name>/  one part of the product: queries.ts, strings.ts, components, <name>.spec.ts
web/src/shared/api/       generated contract, the only HTTP client, error meanings
web/src/shared/ui/        controls and design tokens
web/src/shared/session.ts the token
```

- Imports point one way: app, then features, then shared. Features never import
  each other. Read one feature folder and you have what a change needs.
- Move code to `shared/` when a second feature needs it, not before.
- Name files after what they export, in kebab-case. Use named exports and no
  index files, so one search finds a definition and all its uses.
- Keep files under 250 lines and functions under 80. Split by what the parts do.

## Data

1. Change the view or command in SQL first. Then run `make contracts`.
2. Add a `queryOptions` or `mutationOptions` to the feature's `queries.ts`,
   using the generated view or command. Nothing else calls the API.
3. Use it in a component with `useQuery` or `useMutation`.

- Server data lives in TanStack Query and nowhere else. Never copy it to state.
- Render the events and derived values the view returns. Never compare a workflow
  state, compute an amount or check a role to decide what is allowed. If the
  view lacks something, add a column.
- Create a request key where the user acts and pass it to `mutate`. Only retry a
  command that takes a request key.
- Refetch after a command instead of guessing its result. No optimistic updates
  to workflow states.
- Tell a refusal from a lost answer with `isRefusal`. After a lost answer, never say
  that nothing changed.

## Components

- Handle loading, empty, error, refused and done on every screen.
- Avoid effects. Compute while rendering, act in event handlers and read with
  `useQuery`. A hook in `shared/` may wrap a real outside system.
- Use the controls in `shared/ui`. Extend them there when one is missing.
- Style with CSS modules and the tokens in `tokens.css`.
- Put every visible word and accessible name in the feature's `strings.ts` and
  add the feature to `app/i18n.ts`.
- Use native forms. Let the browser catch typing slips and let SQL decide what
  is valid. Show its refusal next to the cause and keep what was typed.
- Add `@tanstack/react-router` when the product gets a second page. Keep filters
  and selected items in the URL.

## Tests

- Test each state in the feature's spec through what a user sees, with
  `api.answer`. Importing `test` from `test/fixtures` adds the WCAG, script error
  and phone width checks. Test product rules in SQL, not here.
- Keep `test/journey.spec.ts` on the main journey against the real database.
- Automated checks find only some accessibility problems. Try new screens with
  the keyboard too.

## Exceptions

Disable comments have no effect. If a rule is wrong for one file, or the approved
stack cannot do something, add an entry with the reason to `web/exceptions.json`
and point it out in the PR:

```json
{
  "dependencies": { "some-package": "What the stack cannot do and why it matters here" },
  "lint": [{ "file": "src/shared/ui/chart.tsx", "rule": "max-lines-per-function", "reason": "Why this one file differs" }]
}
```

If a rule is wrong for every product, change it upstream in Product Scaffold.
