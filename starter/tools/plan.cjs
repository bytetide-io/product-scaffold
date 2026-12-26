// Checks that a plan is complete enough to approve. It cannot judge whether it is good.
const fs = require('node:fs')
const path = require('node:path')
const template = path.resolve(__dirname, '../.claude/skills/new-project/plan-template.md')

function outline(text) {
  const plain = text.replace(/\r/g, '').replace(/<!--[\s\S]*?-->/g, '').replace(/^```[\s\S]*?^```/gm, 'sketch')
  const parts = plain.split(/^## +/m)
  const sections = new Map(parts.slice(1).map(part => {
    const [title, ...body] = part.split('\n')
    return [title.trim(), body.join('\n').trim()]
  }))
  return { intro: parts[0], sections }
}

// Table rows without the separator, and without the header unless asked, each as a list of trimmed cells.
function rows(body = '', header = false) {
  const cells = body.split('\n').filter(line => line.trim().startsWith('|'))
    .map(line => line.trim().replace(/^\||\|$/g, '').split(/(?<!\\)\|/).map(cell => cell.trim()))
  return cells.filter((row, i) => {
    const separator = r => r?.every(cell => /^:?-+:?$/.test(cell))
    return !separator(row) && (header || !separator(cells[i + 1]))
  })
}

// Labelled fields such as **Main user:** with the text that follows each.
function fields(body = '') {
  const parts = body.split(/^\*\*([^*\n]+):\*\*/m)
  return new Map(parts.flatMap((label, i) => i % 2 ? [[label, parts[i + 1].replace(/^#[\s\S]*/m, '').trim()]] : []))
}

const skipped = body => /not applicable,? because \S/i.test(body ?? '')
const realDate = day => new Date(day).toJSON()?.startsWith(day)
const ruleIds = body => [...body.matchAll(/\bRules:(.*)/g)].flatMap(([, list]) => list.match(/\bR\d+\b/g) ?? [])

function problems(text, reference = fs.readFileSync(template, 'utf8')) {
  const { intro, sections } = outline(text)
  const found = []
  for (const [title, expected] of outline(reference).sections) {
    const body = sections.get(title)
    if (!body) {
      found.push(`${body === undefined ? 'Missing' : 'Empty'} section: ${title}`)
      continue
    }
    if (/\b(TODO|TBD)\b/.test(body)) found.push(`TODO left in: ${title}`)
    const entries = rows(body)
    const tables = body.split(/^(?!\s*\|).*$/m).map(table => rows(table, true))
    if (tables.some(([header, ...rest]) => rest.some(row => row.length !== header.length || row.some(cell => !cell)))) {
      found.push(`Empty or missing table cell in: ${title}`)
    }
    if (skipped(body)) continue
    const none = title === 'Open questions' && /^none\b/im.test(body)
    if (rows(expected).length && !entries.length && !none) found.push(`No table rows in: ${title}`)
    const filled = fields(body)
    for (const label of fields(expected).keys()) if (!filled.get(label)) found.push(`Nothing under "${label}" in: ${title}`)
  }
  if (/\b(TODO|TBD)\b/.test(intro)) found.push('TODO left above the first section')
  if (/^```[\s\S]*?\b(TODO|TBD)\b[\s\S]*?^```/m.test(text)) found.push('TODO left in a sketch')

  const ids = rows(sections.get('Rules')).map(row => row[0])
  const plan = sections.get('Slices') ?? ''
  const slices = new Set(ruleIds(plan))
  const first = plan.split(/^### +/m).find(part => /^Slice 1\b/.test(part))
  if (!first) found.push('Slices has no "### Slice 1" heading')
  else if (ids.length && !ruleIds(first).length) found.push('Slice 1 delivers no rule')
  for (const id of ids) {
    if (!/^R\d+$/.test(id)) found.push(`Rule ID must look like R1: ${id}`)
    else if (!slices.has(id)) found.push(`No slice delivers rule ${id}`)
  }
  for (const id of new Set(ids.filter((id, i) => ids.indexOf(id) !== i))) found.push(`Rule ID used twice: ${id}`)
  for (const id of slices) if (!ids.includes(id)) found.push(`Slices names an unknown rule ${id}`)
  for (const [question, , blocks = ''] of rows(sections.get('Open questions'))) {
    const waits = blocks.toLowerCase().split(/, */)
    if (waits.includes('slice 1')) found.push(`Question blocks slice 1: ${question}`)
    else if (!waits.every(wait => /^(slice \d+|launch|nothing)$/.test(wait))) {
      found.push(`Blocks must be a slice such as "slice 2", "launch" or "nothing": ${question}`)
    }
  }
  const approval = intro.match(/^Status: approved by (?!NAME\b)\S.* on (\d{4}-\d{2}-\d{2})\s*$/m)
  if (!approval || !realDate(approval[1])) {
    found.push('Not approved. Once the owner says yes, write "Status: approved by NAME on YYYY-MM-DD"')
  }
  return found
}

module.exports = { problems }

if (require.main === module) {
  const file = process.argv[2] ?? 'docs/plan.md'
  if (!fs.existsSync(file)) {
    console.error(`${file} does not exist. Plan the product with the new-project skill first.`)
    process.exit(1)
  }
  const found = problems(fs.readFileSync(file, 'utf8'))
  for (const problem of found) console.error(`- ${problem}`)
  if (found.length) process.exit(1)
  console.log(`${file} is complete and approved`)
}
