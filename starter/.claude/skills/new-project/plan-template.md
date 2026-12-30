# Plan: TODO product name

Status: draft

<!-- Replace every TODO. "Not applicable, because..." is a valid answer.
     Mark claims about users as observed, reported or assumed. -->

## Problem

TODO One specific story: who was trying to do what, what happened, what it cost them.

**Today they:** TODO the workaround or product they use now, and what is wrong with it

**Evidence:** TODO each claim with its label and source

**Why build it:** TODO why buying or adapting something that exists is not enough

## People

**Main user:** TODO one kind of person, their goal, how often they do this and where

**Others affected:** TODO other users, the buyer if different, administrators, support, and who is not served

**Decides:** TODO who approves this plan and who settles business questions

## Outcome

**Launch note:** TODO one paragraph to the main user, written as if it shipped today. What can they do now?

**Success:** TODO one number, its value today, the target and the date

**Stop if:** TODO the result that would make us stop or rethink

## Appetite and no-gos

**Appetite:** TODO how much calendar time and owner attention this is worth, before anything is estimated

**Reality check:** TODO what similar projects took, and what is cut first if time runs out

**No-gos:** TODO what the first version will not do, each with a reason

## Assumptions

Riskiest first. Kind is value, usability, feasibility, viability or ethics.

| ID | We believe | Kind | If wrong | Cheapest test and pass mark | Result |
|---|---|---|---|---|---|
| A1 | TODO | TODO | TODO | TODO | TODO passed, failed, or untested and accepted by NAME |

## Language and events

| Word | Meaning here | Not to be confused with |
|---|---|---|
| TODO | TODO | TODO |

**Events in order:** TODO what happens in the business, in the past tense

**Records:** TODO the main records, what identifies each, and what must change together

## Rules

One testable sentence for each rule, with the exact limit, and the time zone if it involves time.

| ID | Rule | Refused when | Source |
|---|---|---|---|
| R1 | TODO | TODO | TODO owner, law or contract |

## Access

**Data boundary:** TODO what separates one customer's data from another's

**Identity:** TODO how people sign in, who may sign up, how an account is matched to an existing customer, and who makes someone staff

| Command or view | Who may use it | Refused when | A retry returns |
|---|---|---|---|
| TODO | TODO | TODO wrong person, rule IDs | TODO |

## Workflows

TODO For each lifecycle: the states, the events each state accepts and who sends them. Say which need a statechart and which only need a status column.

## Experience

**Main journey:** TODO the steps from left to right, from what triggers it to the goal

**Screens:** TODO each place, what people see and can do there, and where each action leads

**States:** TODO empty, loading, error, refused and success for each screen in slice 1

**Feel:** TODO devices, accessibility target, languages, tone, and two or three products to learn from

**Tried by:** TODO who tried the prototype and what changed, or when that will happen

## Operations

**Volumes:** TODO users, records and peak use at launch and in a year

**Quality:** TODO targets with numbers for speed, availability, acceptable data loss and recovery time

**Data duties:** TODO personal data, retention, deletion, audit and the laws that apply

**Misuse:** TODO the data or action most worth attacking, who would try, the worst that could happen, and the rule or limit that stops it

**Outside services:** TODO each one, why it is needed, and what happens when it is slow, down or called twice

**Running it:** TODO who gets told when it breaks, what they look at, and the monthly cost ceiling

## Key decisions

Choices that are hard to reverse.

| Decision | Alternative considered | Why | Cost to change later |
|---|---|---|---|
| TODO | TODO | TODO | TODO |

## Slices

Each slice is usable from screen to database. List every rule by ID, without ranges.

### Slice 1: TODO what someone can do afterwards

**Rules:** TODO R1

**Commands and views:** TODO each one from Access, and how the records it depends on get there if no slice has built that yet

**Setup:** TODO hosting, sign-in and senders this slice needs, and who provides them

**Proves:** TODO the assumption or technical risk this settles

**Done when:** TODO the accepted cases, the refused cases and the journey someone can complete

**Sample approval workflow:** TODO kept until when, or removed how

### Later

TODO why in this order

- Slice 2: TODO what someone can do, with which commands. Rules: TODO list them

## Risks

| What could sink this | Early sign | What we do about it |
|---|---|---|
| TODO | TODO | TODO |

## Open questions

In Blocks, write the slice that must wait for the answer, "launch" or "nothing".

| Question | Who answers | Blocks |
|---|---|---|
| TODO | TODO | TODO |
