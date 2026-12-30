// Offline preview of the same validated model used for SQL generation.
const fs = require('node:fs')
const path = require('node:path')
module.exports = function preview(base, {initial, states, edges, parents, initials}) {
  const directory = '.chart-preview'
  fs.mkdirSync(directory, {recursive: true})
  const file = path.resolve(directory, base + '.html')
  // All interpolated strings are restricted to the chart compiler's identifiers.
  const cards = parent => [...states].filter(([id]) => parents.get(id) === parent).map(([id, final]) => {
    const actions = edges.filter(e => e.from === id).map(e => e.event.startsWith('done.')
      ? '<p>When finished → ' + e.target + '</p>'
      : '<button data-from="' + id + '" data-next="' + e.target + '">' + e.event + ' → ' + e.target + '</button>')
    return '<section id="' + id + '"><small>' + (final ? 'Final' : initials.has(id) ? 'Initial' : 'State') +
      '</small><h2>' + id + '</h2>' + actions.join('') + cards(id) + '</section>'
  }).join('')
  const model = {
    parents: Object.fromEntries(parents),
    first: Object.fromEntries([...initials].filter(id => parents.get(id)).map(id => [parents.get(id), id])),
    finals: [...states].filter(([, final]) => final).map(([id]) => id),
    done: Object.fromEntries(edges.filter(e => e.event.startsWith('done.')).map(e => [e.from, e.target]))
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
<p>Choose an event on the active state. No database calls are made.</p>
<main>${cards(null)}</main>
<output aria-live="polite"></output><button id="reset">Reset</button>
<script>
const chart = ${JSON.stringify(model)}
const trail = []
function show(id) {
  while (chart.first[id]) id = chart.first[id]
  trail.push(id)
  const parent = chart.parents[id]
  if (chart.finals.includes(id) && chart.done[parent]) return show(chart.done[parent])
  const active = new Set()
  for (let at = id; at; at = chart.parents[at]) active.add(at)
  for (const node of document.querySelectorAll('section')) node.classList.toggle('active',active.has(node.id))
  for (const b of document.querySelectorAll('[data-from]')) b.disabled = !active.has(b.dataset.from)
  document.querySelector('output').textContent = trail.join(' → ')
}
for (const b of document.querySelectorAll('[data-next]')) b.onclick = () => show(b.dataset.next)
document.querySelector('#reset').onclick = () => { trail.length = 0; show('${initial}') }
show('${initial}')
</script></html>`)
  console.log('Open ' + file)
}
