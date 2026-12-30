# Planning methods by stage

Use the questions that matter for this project. They are prompts for
thinking, not a form to read out to the owner.

## 1. Problem

*Working Backwards, The Mom Test, Inspired, Software Requirements*

- Ask for the last time it happened. What did they do, step by step? What did
  it cost? What have they already tried? Past behavior is evidence. "I would
  definitely use that" is not.
- A compliment proves nothing. Time, an introduction or money does. Has
  anyone given one of those?
- If the owner describes a feature, ask what it would let someone do. Keep
  asking until you reach a goal the user would recognize.
- Pick one main user. A product for everyone gives you no way to settle an
  argument about the design. In business software the buyer and the user often
  differ, so write down both.
- Write the launch note before the solution. If it would not make the main
  user want the product, rewrite the note. That is cheaper than rewriting
  the product.
- Look for what exists. Name the closest three alternatives, including a
  spreadsheet and doing nothing, and why people would leave them.
- If the owner has not spoken to users, suggest three to five conversations and
  draft the questions. Planning can continue meanwhile. The claims stay assumed.

## 2. Boundaries

*Shape Up, How Big Things Get Done, Software Estimation*

- Ask what this is worth before asking what it takes. The appetite is a budget
  that shapes the solution. When time runs out, cut scope and keep the date.
- When agents write the code, the owner's time for decisions, review and testing
  with users is often the real limit. Budget it.
- Then take the outside view. Find what similar projects really took, and assume
  this one is ordinary. In a study of 1,471 IT projects, costs ran over by
  27% on average, but one in six ran over by about 200%. Protect against the
  bad tail, since the average hides it.
- Keep three numbers apart: the target someone wants, the estimate (always a
  range) and the commitment. An estimate made from an idea alone can be wrong by
  four times in either direction. It narrows only as decisions are made.
- Write no-gos the reader might expect to be included. "No mobile app" helps.
  "No scope creep" does not.
- If the idea does not fit, offer a smaller version that solves the story in
  the Problem section. Do not quietly plan the large one.

## 3. Assumptions

*Inspired, Continuous Discovery Habits, Sprint*

- Walk through the launch note and list what must be true at each step. Will
  they want it? Can they use it? Can we build it? Does it work for the
  business, including sales, law and cost? Could it harm someone?
- Rank by damage if wrong, then by how little evidence there is. Test the top
  one or two before building.
- Choose the cheapest test that could prove you wrong, and set the pass mark
  first. "Four of five bookkeepers finish the VAT report unaided" is a test.
  "Get feedback" is not.

| Doubt | Cheap tests |
|---|---|
| Value | Conversations about past behavior, a request for a deposit or a pilot, doing the job by hand for one customer |
| Usability | A clickable prototype with three to five people |
| Feasibility | A throwaway experiment against the real provider or real data |
| Viability | One conversation each with whoever sells, supports or signs off on it, a check of the law, a rough unit cost |

- You can build prototypes and run experiments yourself. Only people can
  answer value and usability, so prepare the test and hand it to the owner.

## 4. Domain

*Domain-Driven Design, Introducing EventStorming, Software Requirements*

1. List what happens in the business as past-tense events, in time order:
   "invoice sent", "payment received". Include the unhappy ones: refunded,
   expired, disputed, corrected.
2. For each event, name the command that causes it, who gives it, and what they
   must see to decide. Find the automatic reactions: "whenever X, then Y".
3. Mark every disagreement, exception and "it depends". Those are where the
   missing rules are.
4. Fix the vocabulary. One word for one thing, the word the users use, in the
   tables, commands and screens alike. If a word means two things to
   two groups, those are two concepts.
5. Decide what must change together in one transaction. Everything else can
   follow through the queue.
6. Separate what makes this product special from the generic parts, such as
   sign-in, payments and email. Put the effort in the first and buy the second.

Every "only", "must" or "not served" anywhere in the plan is a rule with a
refusal. If it is not worth a rule, delete it.

Try every command against these:

- Who else might call it? A wrong user, another customer, someone who just
  lost access, a background job?
- What if it is called twice, late, out of order, or by two people at once?
- What are the limits? Zero, negative, the maximum, a missing value, midnight,
  a leap day, another time zone or currency, rounding?
- Can it be undone or corrected? By whom, until when, and does the
  history stay?
- What happens to it when a related record is changed or deleted?

For regulated work, find the current official text and cite it as the rule's
source. Say when a professional needs to confirm your reading.

## 6. Operations

*Release It!, A Philosophy of Software Design, The Mythical Man-Month,
The Pragmatic Programmer*

- Give quality a number. "Fast" becomes "the invoice list opens within a second
  with 10,000 invoices".
- Spend ten minutes as the attacker. What would you steal, change or make expensive?
  Name the rule, limit or alert that stops you. If there is none, it is a missing rule.
- For each outside service: what if it refuses the connection, accepts it and
  never answers, answers after two minutes, or succeeds and the reply is lost?
  Set the timeout, the retry limit, and what the user sees meanwhile.
- Design the hardest part twice, with two really different approaches, and
  compare them. The first idea is seldom the best one.
- Ask how each decision could be reversed. Spend thought on those that cannot,
  and decide the others quickly.
- Keep one coherent set of ideas. A good feature that does not fit the
  rest makes the whole harder to use. Leave it out.
- Prefer rules that remove an error over rules that handle it. "Cancelling a
  cancelled booking does nothing" needs no error message.
- For a rewrite or a second version, list what is deliberately not being
  added. This is where every idea left out of the first one tries to return.

## 7. Slices

*User Story Mapping, The Pragmatic Programmer, Shape Up*

1. Lay the main journey out left to right. Under each step, list what people
   might do there, the essential parts at the top.
2. Draw a line across the map just deep enough for the main user to reach their
   goal once. That is slice 1. "All the tables" is not a slice, because
   nobody can use it.
3. Order the rest by what teaches the most or removes the most risk, then by
   value. Put the part you are least sure you can build early.
4. Slice 1 is production code, small but with permissions, tests and
   deployment. A prototype answers a question and is thrown away. Do not
   confuse them.
5. Write "done" as things to see: a refused case for each rule, and a journey
   someone completes.
6. If slice 1 needs more than about a quarter of the appetite, cut it again.

Look for traps before settling the order: technical work nobody here has
done, parts assumed to fit together, a design problem assumed to be
solvable, and a hard decision that has been put off.

## 8. Challenge

*How Big Things Get Done, Klein's pre-mortem*

- Say "it has failed", not "it might fail". The certainty makes it easier
  to name causes people were being polite about.
- Cover people, money, law, dependence on one supplier or person, data loss,
  and nobody using it, as well as the technology.
- A risk needs an early sign you would notice and something you will do. Drop
  the ones where neither would change the plan.
