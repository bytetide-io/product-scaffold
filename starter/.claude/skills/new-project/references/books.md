# Where the method comes from

Nobody can name the best books objectively. These were chosen because they
recur in [expert](https://amontalenti.com/2020/11/28/definitive-reading-list)
[reading](https://hci.rwth-aachen.de/HCIBooks) lists or in a
[survey of about 327 UX readers](https://blog.uxtweak.com/ux-books-and-ux-design-books/),
or because they answer a planning question the others leave open.

This is not a claim to have read every book cover to cover. The Shape Up
chapters on shaping are free online and were read directly. The rest draws on authors' own
articles and samples, publishers' contents pages and published notes, linked
below. Read the book before relying on a detail.

## Planning and building

| Book | What the skill uses | Checked against |
|---|---|---|
| *How Big Things Get Done*, Flyvbjerg and Gardner | Plan slowly, build fast. Judge a project by what similar ones really took. Expect rare, very large overruns | [Notes](https://performativebafflement.substack.com/p/how-big-things-get-done-bent-flyvbjerg), [study of 1,471 IT projects](https://arxiv.org/abs/1304.0265) |
| *Working Backwards*, Bryar and Carr | Write the launch announcement first and rewrite it until it is worth building | [Author's guide](https://coda.io/@colin-bryar/working-backwards-how-write-an-amazon-pr-faq) |
| *The Mom Test*, Fitzpatrick | Ask about past behavior. Trust commitments, not compliments | [Notes](https://mtlynch.io/book-reports/the-mom-test/) |
| *Inspired*, Cagan | Settle value, usability, feasibility and viability before building | [Author's article](https://svpg.com/product-risk-taxonomies), [notes](https://evansamek.substack.com/p/summary-inspired) |
| *Continuous Discovery Habits*, Torres | List assumptions, add ethics, test the riskiest with a pass mark set first | [Notes](https://evansamek.substack.com/p/summary-continuous-discovery-habits) |
| *Shape Up*, Singer | Appetite, no-gos, rabbit holes, and flows sketched in words | [Free book](https://basecamp.com/shapeup/1.5-chapter-06) |
| *User Story Mapping*, Patton | Lay out the whole journey, then cut thin slices that each reach a goal | [Guide crediting Patton](https://pintergreg.github.io/software-engineering/resources/quickstart-guide-to-user-story-mapping.pdf) |
| *Software Requirements*, Wiegers and Beatty | Business rules, quality with numbers, named decision makers, glossary | [Practices in the companion book](https://www.oreilly.com/library/view/software-requirements-essentials/9780138190279/index.xhtml) |
| *Software Estimation*, McConnell | Targets, estimates and commitments differ. Decisions narrow an estimate, time alone does not | [Author's paper](https://www.construx.com/wp-content/uploads/2019/02/CxWhitePaper_ConeOfUncertainty.pdf) |
| *Domain-Driven Design*, Evans | One shared language, a clear core, and records that change together | [Author's reference](https://domainlanguage.com/wp-content/uploads/2016/05/DDD_Reference_2015-03.pdf) |
| *Introducing EventStorming*, Brandolini | Find rules by listing events, commands, reactions and disagreements | [Glossary](https://www.github.com/ddd-crew/eventstorming-glossary-cheat-sheet) |
| *The Mythical Man-Month*, Brooks | One coherent design. Beware the overloaded second version | [Summary](https://en.wikipedia.org/wiki/The_Mythical_Man-Month), [Fowler's view](https://martinfowler.com/bliki/MythicalManMonth.html) |
| *The Pragmatic Programmer*, Thomas and Hunt | A thin working path you keep, and prototypes you throw away | [Author interview](https://www.artima.com/articles/tracer-bullets-and-prototypes) |
| *A Philosophy of Software Design*, Ousterhout | Design hard parts twice. Remove errors by definition | [Notes](https://lethain.com/notes-philosophy-software-design/) |
| *Release It!*, Nygard | Plan for every outside service to be slow, down or ambiguous | [Notes](https://jbcodeforce.github.io/coding/release_it) |

## User experience

| Book | What the skill uses | Checked against |
|---|---|---|
| *The Design of Everyday Things*, Norman | Make possible actions and their results visible. Design for error | [Summary](https://en.wikipedia.org/wiki/The_Design_of_Everyday_Things), [lecture notes](https://faculty.cc.gatech.edu/~stasko/6750/Talks/08-doet-abowd.pdf) |
| *About Face*, Cooper and others | One main user and their goal. Remove work that serves only the software. Design for regular users | [Publisher's sample](https://content.e-bookshelf.de/media/reading/L-2765056-24970673a1.pdf) |
| *Don't Make Me Think* and *Rocket Surgery Made Easy*, Krug | Obvious pages, few words, small and frequent tests, smallest fix first | [Notes](https://medium.com/low-pass-filter/dont-make-me-think-4763547bc1cc), [review](https://www.web-developpeur.com/en/library/dont-make-me-think/), [testing notes](https://github.com/pete21/book-notes/blob/master/rocket-surgery-made-easy.markdown) |
| *The Elements of User Experience*, Garrett | Strategy, scope, structure, skeleton, surface, in that order | [Course notes](https://ccnmtl.columbia.edu/enhanced/noted/how_to_design_an_educational_user_experience.html) |
| *Refactoring UI*, Wathan and Schoger | Start with a feature, without color, from a small set of sizes. Plan the empty state | [Notes](https://sglavoie-github-io.pages.dev/posts/2023/09/09/book-summary-refactoring-ui/) |
| *Sprint*, Knapp and others | Test a realistic facade with a few people before building | [Author's guide](https://gv.com/sprint/) |

Two articles fill gaps: [Nielsen's ten heuristics](https://www.nngroup.com/articles/ten-usability-heuristics/)
and [Klein's pre-mortem](https://comprobo24.github.io/assignments/performing_a_project_premortem.pdf).

## Where they disagree

- **Budget or estimate?** Singer sets a budget and shapes the work to fit.
  McConnell and Flyvbjerg forecast. The skill sets the appetite first, then uses
  similar projects to test whether it is believable.
- **Throw the first version away?** Brooks first said to plan for it, then
  [reportedly called that too simplistic](https://tbray.org/ongoing/When/200x/2008/08/22/Build-One-to-Throw-Away).
  The skill throws prototypes away and keeps slice 1.
- **Three or five testers?** Krug says three, and
  [Nielsen says five](https://nngroup.com/articles/why-you-only-need-to-test-with-5-users/).
  Both prefer several small rounds to one large one, so the skill says three to five.
- **How much planning?** Flyvbjerg wants thorough planning. Torres wants
  discovery that never ends. The skill settles what is expensive to change,
  names what is open, and revisits the plan after every slice.
