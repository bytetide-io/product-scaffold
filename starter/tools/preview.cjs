// Offline preview of the same validated model used for SQL generation.
const fs = require('node:fs')
const path = require('node:path')
module.exports = function preview(base, {states, edges, parents, parallels, initials, flat}) {
  const directory = '.chart-preview'
  fs.mkdirSync(directory, {recursive: true})
  const file = path.resolve(directory, base + '.html')
  // All interpolated strings are restricted to the chart compiler's identifiers.
  const cards = parent => [...states].filter(([id]) => parents.get(id) === parent).map(([id, final]) => {
    const actions = edges.filter(e => e.from === id).map(e => e.event.startsWith('done.')
      ? '<p>When finished → ' + e.target + '</p>'
      : '<button data-from="' + id + '" data-event="' + e.event + '">' + e.event + ' → ' + e.target + '</button>')
    return '<section id="' + id + '"><small>' + (parallels.has(id) ? 'All parts at once' : final ? 'Final' : initials.has(id) ? 'Initial' : 'State') +
      '</small><h2>' + id + '</h2>' + actions.join('') + cards(id) + '</section>'
  }).join('')
  // The browser follows the same rows as the database.
  const model = {
    start: flat.states.find(s => s.start).id,
    active: Object.fromEntries(flat.states.map(s => [s.id, s.active])),
    next: Object.fromEntries(flat.transitions.map(t => [t.from + ' ' + t.event, t.to]))
  }
  fs.writeFileSync(file, `<!doctype html><html lang="en"><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${base}</title>
<style>
body{font:16px system-ui;color:#14372e;background:#f4f6f2;margin:6vw}
main{display:flex;align-items:flex-start;gap:1rem;flex-wrap:wrap;margin:2rem 0}
section{border:2px solid #d5dfda;padding:1.4rem;background:white;border-radius:12px;min-width:12rem}
section section{margin-top:1rem}
section.active{border-color:#15735c;box-shadow:0 4px 16px #193d3322}
button{display:block;font:inherit;padding:.6rem 1rem;border:0;border-radius:6px;margin:.4rem 0}
button:enabled{background:#135849;color:white;cursor:pointer}
small{letter-spacing:.12em;text-transform:uppercase}output{overflow-wrap:anywhere}
</style>
<small>SCXML · local simulation</small><h1>${base}</h1>
<p>Choose an event on an active state. No database calls are made.</p>
<main>${cards(null)}</main>
<output aria-live="polite"></output><button id="reset">Reset</button>
<script>
const chart = ${JSON.stringify(model)}
const trail = []
function show(id) {
  trail.push(id)
  const active = chart.active[id]
  for (const node of document.querySelectorAll('section')) node.classList.toggle('active',active.includes(node.id))
  for (const b of document.querySelectorAll('[data-from]')) b.disabled = !active.includes(b.dataset.from)
  document.querySelector('output').textContent = trail.join(' → ')
}
for (const b of document.querySelectorAll('[data-from]'))
  b.onclick = () => show(chart.next[trail.at(-1) + ' ' + b.dataset.event])
document.querySelector('button#reset').onclick = () => { trail.length = 0; show(chart.start) }
show(chart.start)
</script></html>`)
  console.log('Open ' + file)
}
