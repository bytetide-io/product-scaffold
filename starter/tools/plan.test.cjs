const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const { problems } = require('./plan.cjs')

const template = fs.readFileSync(path.resolve(__dirname, '../.claude/skills/new-project/plan-template.md'), 'utf8')
const complete = template.replace('TODO list them', 'R2').replaceAll('TODO', 'Decided')
  .replace(/^\| R1 .*$/m, '$&\n| R2 | Sent | Always | Owner |')
  .replace(/(\| Decided \| Decided \|) Decided \|\s*$/, '$1 slice 2 |')
  .replace('Status: draft', 'Status: approved by Kim Holm on 2026-01-31')
const change = (from, to) => {
  assert.ok(complete.includes(from), `Template no longer contains ${from}`)
  return problems(complete.replace(from, to))
}

test('accepts a finished plan and refuses the untouched template', () => {
  assert.deepEqual(problems(complete), [])
  assert.ok(problems(template).includes('TODO left in: Problem'))
})

test('refuses a plan nobody approved', () => {
  for (const status of ['Status: draft', 'Status: approved by Kim Holm',
    'Status: approved by NAME on 2026-01-31', 'Status: approved by Kim Holm on 2026-02-31']) {
    assert.match(change('Status: approved by Kim Holm on 2026-01-31', status).join(), /^Not approved/)
  }
})

test('refuses missing sections and empty cells', () => {
  assert.deepEqual(change('## Risks', '## Worries'), ['Missing section: Risks'])
  assert.deepEqual(change('| R1 | Decided |', '| R1 | |'), ['Empty or missing table cell in: Rules'])
  assert.deepEqual(change('| R1 | Decided |', '| R1 |'), ['Empty or missing table cell in: Rules'])
  assert.deepEqual(problems(complete.replace(/(\*\*Success:\*\*).*/, '$1')), ['Nothing under "Success" in: Outcome'])
  assert.deepEqual(problems(complete.replace(/(\*\*Sample approval workflow:\*\*).*/, '$1')), ['Nothing under "Sample approval workflow" in: Slices'])
  assert.deepEqual(problems(complete.replace(/^\| A1 .*\n/m, '')), ['No table rows in: Assumptions'])
  assert.deepEqual(problems(complete.replace(/(## Workflows\n)[^#]*/, '$1\nTBD\n\n')), ['TODO left in: Workflows'])
})

test('traces rules to slices in both directions', () => {
  const row = '| R2 | Sent | Always | Owner |'
  assert.deepEqual(change(row, `${row}\n| R3 | Sent | Always | Owner |`), ['No slice delivers rule R3'])
  assert.deepEqual(change('Rules: R2', 'Rules: R2, R9'), ['Slices names an unknown rule R9'])
  assert.deepEqual(change('Rules: R2', 'Stored in Cloudflare R7. Rules: R2'), [])
  assert.deepEqual(change('Rules: R2', 'R2 is left out'), ['No slice delivers rule R2'])
  assert.deepEqual(change(row, `${row}\n${row}`), ['Rule ID used twice: R2'])
  assert.deepEqual(change('**Rules:** Decided R1', '**Rules:** none'), ['Slice 1 delivers no rule', 'No slice delivers rule R1'])
  assert.deepEqual(change('### Slice 1:', '### First:'), ['Slices has no "### Slice 1" heading'])
})

test('refuses questions that block slice 1 and unclear answers', () => {
  const ask = blocks => change('| Decided | Decided | slice 2 |', `| Who pays? | Kim | ${blocks} |`)
  assert.deepEqual(ask('Slice 1, launch'), ['Question blocks slice 1: Who pays?'])
  assert.deepEqual(ask('slice 12'), [])
  assert.match(ask('the first slice').join(), /^Blocks must be a slice/)
})

test('accepts a section that does not apply', () => {
  assert.deepEqual(problems(complete.replace(/(## Risks\n)[^#]*/, '$1\nNot applicable, because this is a demo.\n\n')), [])
  assert.deepEqual(problems(complete.replace(/(## Open questions\n)[^#]*/, '$1\nNone.\n')), [])
})

test('accepts a second table of another width', () => {
  assert.deepEqual(change('## Operations', '| Extra | Table |\n|---|---|\n| a | b |\n\n## Operations'), [])
})

test('ignores headings and tables inside sketches', () => {
  assert.deepEqual(change('## Operations', '```\n## Not a section\n| | |\n```\n\n## Operations'), [])
  assert.deepEqual(change('## Operations', '```\nTODO\n```\n\n## Operations'), ['TODO left in a sketch'])
})
