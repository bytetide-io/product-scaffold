---
name: new-project
description: Plan a new product before any of it is built. Use when someone describes a product idea, starts a project from this scaffold, asks what to build first, or asks for a feature while docs/plan.md is missing or still a draft. Produces an approved docs/plan.md.
argument-hint: "[what you want to build]"
---

# Plan a new project

Turn an idea into `docs/plan.md`, a plan the owner has approved and an agent
can build from without inventing business decisions. The method comes from
the [books listed here](references/books.md).

**Write no product code until the plan is approved.** That covers migrations,
charts, API commands, React screens and Go. Throwaway prototypes and technical
experiments are welcome. Keep them outside the repository's product folders
and never promote them into the product.

Plan the decisions that are expensive to change: the problem, the rules, who
can do what, the shape of the data and the order of work. Name the details
you are leaving open. A plan that settles every button label is as wrong as
one that skips the refund rule.

## How to work with the owner

- Start from what they already gave you. Read the repository, linked documents
  and `docs/plan.md` if it exists, and continue from the first unfinished section.
- Look things up yourself: competitors, laws, provider limits, prices. Ask
  the owner only what they alone can know or decide.
- Ask at most four questions at a time, the ones that change the plan most
  first. Offer a recommended answer to each, with what it would cost to be
  wrong. Use the question tool if you have one.
- Label every claim about users as **observed** (someone did it, with a source),
  **reported** (a user said it) or **assumed**. The owner's belief is assumed.
  Never invent interviews, users or numbers.
- Push back. Say so when the idea is too large for its appetite, when an
  existing product already solves it, or when nothing shows the problem is real.
- If the owner says "you decide", decide, and record it as an assumption with
  the reason. Permissions, money, legal duties and deleting data still
  need their explicit yes.
- Save the plan after each stage, so another session can pick it up.

## Stages

Copy [plan-template.md](plan-template.md) to `docs/plan.md`, then work through
the stages in order. Go back when a later stage disproves an earlier one.
Read [planning.md](references/planning.md) before stage 1 and
[experience.md](references/experience.md) before stage 5. They hold the
questions and methods for each stage.

| Stage | Fills in | Finished when |
|---|---|---|
| 1. Problem | Problem, People, Outcome | One real story shows how today fails a named kind of user, and one number would show it is fixed |
| 2. Boundaries | Appetite and no-gos | The owner has said how much time this is worth and what it will not do |
| 3. Assumptions | Assumptions | The belief that would sink the project has been tested, or its Result says the owner accepts the risk |
| 4. Domain | Language and events, Rules, Access, Workflows | Every command says who may call it, when it is refused and what a retry does |
| 5. Experience | Experience | The main journey works as words and arrows, including empty, error and refused states, and people have tried it or a test is planned |
| 6. Operations | Operations, Key decisions | Expected volumes have numbers, the worst misuse has something that stops it, every outside service has a failure plan, and hard-to-reverse choices were compared with an alternative |
| 7. Slices | Slices | Slice 1 is a thin working path from screen to database for the main user. Every rule and command belongs to a slice. The plan says whether slice 1 alone fixes the story in Problem |
| 8. Challenge | Risks, Open questions | The pre-mortem and the review below are done |

Match depth to the stakes. A tool for five colleagues may need a paragraph
per section. Accounting, health or payments need the full treatment. Answer
every section either way. "Not applicable, because..." is a valid answer.

## Fit the plan to this scaffold

- Product rules run in PostgreSQL. Heavy or long work runs in a worker, and SQL checks its result. Write each one so a SQL test can call a
  command and see it accepted or refused. "Handle invoices properly" is
  not a rule. "A sent invoice cannot change its lines" is.
- Use a statechart when people or business rules decide the next step.
  Charts have states, finals and one target for each event in a state. Group
  steps into substates when they share an event, such as cancel. Use a parallel state
  when people work on the same item independently, and check in the command who may send each event.
  A decision that depends on data becomes a check in the command, or a
  separate event.
- Calls the product makes because something changed, such as an email, are queued
  in the transaction and sent after commit by the Go worker. Plan for them
  arriving twice or never.
- The frontend stack, folder structure and checks are
  [already decided](../../../.scaffold/agent/frontend.md). Plan screens and
  states, not libraries.
- The scaffold describes the database, API and worker for Google Cloud in `infra/`. It
  brings no sign-in, email sender or web hosting. Say what slice 1 needs, who sets it
  up and what it costs.
- Every table has row-level security, so decide early what separates one
  customer's data from another's. It is painful to add later.
- The sample approval workflow is a reference to copy from. Slice 1 must
  say when it leaves the product.

## Challenge the plan

1. **Pre-mortem.** Imagine it is six months after launch and the project
   has failed badly. List every reason you can, ask the owner for
   theirs, then change the plan for the likely or costly ones.
2. **Build it in your head.** Give the plan, and nothing else, to a fresh
   reviewer (a subagent if you have one, otherwise a separate pass). Ask:
   "You must build slice 1 from this plan alone. List every business decision
   you would have to invent, every rule you could not test, every
   contradiction, and anything that could be cut. Check each promise in the launch
   note and each event against a slice." Resolve each finding.
3. **Run `make plan-check`.** It finds unfinished sections, rules no slice
   delivers and questions that block slice 1. "Not approved" must be the only line left. It cannot tell whether the
   plan is any good. Steps 1 and 2 do that.

## Get approval

Show the owner a summary that fits on one screen: the problem and for whom,
the appetite, what slice 1 will let someone do, what is left out, the biggest
remaining risk, and each decision you made on their behalf. Ask them to approve
it or change it.

Only the owner can approve. "Go ahead and plan it" is not approval of the plan. If
they are away, finish the draft, list what needs their yes, and stop. After a clear yes, set the status line to
`Status: approved by NAME on YYYY-MM-DD` and run `make plan-check` again.
Never fill that line in yourself because the plan looks complete.

Then:

1. Replace the "Project decisions" text in `CLAUDE.md` with the product in two
   sentences, a link to `docs/plan.md`, any decision an agent needs on every task, and the line "Do not build product
   behavior while docs/plan.md is a draft."
2. Copy each row of Key decisions into `docs/decisions/`, one file each. Later choices go there too.
3. If the project has a tracker, create one issue for each slice and split it
   into one per pull request when work on it starts.
4. Start slice 1 with the `database-change` skill, tests first.

## After approval

Once a slice ships, its SQL tests and charts are the truth about its rules. Link
to them from the plan and stop editing those rules there. After each slice, compare
the result with the outcome and the appetite, update the assumptions and
reorder what is left. If the problem, appetite or a no-go changes, set the
status back to draft and ask the owner again.
