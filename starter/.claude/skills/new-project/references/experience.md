# Experience methods

Work from the bottom up: why it exists, what it does, how it flows, what
goes where, how it looks. Each layer limits the next, so polishing a screen before
the flow is settled wastes the polish. *(The Elements of User Experience)*

## Design the flow in words

*Shape Up, About Face, User Story Mapping*

Write a short scenario of the main user reaching their goal, starting with
what made them open the product. Then list places, what can be done there and
where it leads:

```
Invoice list
  see: number, customer, amount, state. Overdue first
  "New invoice"        -> Edit invoice
Edit invoice (draft)
  customer, lines, due date
  "Send"               -> Confirm send
Confirm send
  who receives it, total, "cannot be changed after sending"
  "Send invoice"       -> Invoice (sent)
  "Keep editing"       -> Edit invoice
```

Walk the scenario through it and look for:

- Steps that serve the software and not the goal: retyping, confirming, choosing
  settings, finding the way back. Remove them or fill in a good default.
- Dead ends and actions with no way back.
- The person who uses this every day. Beginners soon stop being beginners, so
  design for regular use, teach newcomers in passing, and give
  experts shortcuts.

## Check each screen

*Don't Make Me Think, The Design of Everyday Things, Nielsen's heuristics*

- **Orientation.** Dropped here without warning, could someone say what product
  this is, which page, what they can do and how to get back?
- **One obvious next step.** People scan and take the first option that looks
  reasonable. Three easy clicks beat one hard one.
- **Their words.** Use the vocabulary from the plan. Halve the text, then try
  again.
- **What can I do?** Things that can be clicked look like it. Unavailable
  actions are hidden or explain why. PostgreSQL supplies the permitted
  actions, so plan the view that returns them.
- **What happened?** Every action gets an answer: working, done or failed.
  After a lost connection, can the user tell whether it went through?
- **Nothing to remember.** Show what they need to decide on the page where they
  decide.
- **Room for mistakes.** Prevent slips with limits and good defaults. Prefer
  undo to "are you sure?", and keep confirmation for what cannot be undone.
- **Useful errors.** Say what went wrong and what to do, next to the cause, and
  keep what they typed. Plan the text for every refused case in Rules.
- **Honesty.** Show costs, limits and bad news early. Hiding them uses up
  goodwill that is slow to return.

Plan these states for each screen in slice 1: first use with no data, loading,
partly filled, far too much data, error, refused, and done. The empty state is the
first thing a new user sees. Make it say what goes here and offer the first action.

## Set the look early and cheaply

*Refactoring UI*

- Design a real feature first, not the navigation around it.
- Start without color. Use size, weight and spacing to show what matters, and
  quiet the secondary parts instead of shouting the main one.
- Choose a small set of spacing steps, text sizes and colors up front, so
  every screen draws from the same set.
- Aim for WCAG 2.2 level AA unless the owner needs more: keyboard use, visible
  focus, contrast, labels and no meaning carried by color alone. Check which
  accessibility laws apply to the market.

## Try it with people

*Sprint, Rocket Surgery Made Easy*

1. Build a clickable facade of the main journey with realistic data. A single
   HTML file is enough. It has no database and is thrown away.
2. Find three to five people like the main user. Colleagues who know the project
   do not count.
3. Give them a task and no hints: "A customer called to say their invoice is
   wrong. Sort it out." Avoid the words on the buttons.
4. Watch, stay quiet, and ask what they expected. Do not explain or defend.
5. Afterwards, list the worst problems and make the smallest change that fixes
   each. Taking something away often works better than adding an explanation.
6. Test again if the main journey changed.

You can build the prototype, the tasks and the note sheet, and you can check it
against the list above. You cannot stand in for the people. If no one
has tried it, write that in the plan and put the test before the slice that depends on it.
