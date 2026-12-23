// Offline preview of the same validated model used for SQL generation.
const fs = require('node:fs')
const path = require('node:path')
module.exports = function preview(base, initial, states, edges) {
  const directory = '.chart-preview'
  fs.mkdirSync(directory, {recursive: true})
  const file = path.resolve(directory, base + '.html')
  // All interpolated strings are restricted to the chart compiler's identifiers.
  const cards = [...states].map(([id, final]) => {
    const actions = edges.filter(e => e.from === id).map(e =>
      '<button data-next="' + e.target + '">' + e.event + ' → ' + e.target + '</button>')
    return '<section id="' + id + '"><small>' + (final ? 'Final' : id === initial ? 'Initial' : 'State') +
      '</small><h2>' + id + '</h2>' + actions.join('') + '</section>'
  })
  fs.writeFileSync(file, `<!doctype html><html lang="en"><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${base}</title>
<style>
body{font:16px system-ui;color:#14372e;background:#f4f6f2;margin:6vw}
main{display:flex;gap:1rem;flex-wrap:wrap;margin:2rem 0}
section{border:2px solid #d5dfda;padding:1.4rem;background:white;border-radius:12px;min-width:12rem}
section.active{border-color:#15735c;box-shadow:0 4px 16px #193d3322}
button{display:block;font:inherit;padding:.6rem 1rem;border:0;border-radius:6px;margin:.4rem 0}
button:enabled{background:#135849;color:white;cursor:pointer}
small{letter-spacing:.12em;text-transform:uppercase}output{overflow-wrap:anywhere}
</style>
<small>SCXML · local simulation</small><h1>${base}</h1>
<p>Choose an event on the active state. No database calls are made.</p>
<main>${cards.join('')}</main>
<output aria-live="polite"></output><button id="reset">Reset</button>
<script>
const trail = []
function show(id) {
  trail.push(id)
  for (const node of document.querySelectorAll('section')) {
    node.classList.toggle('active',node.id === id)
    for (const b of node.querySelectorAll('button')) b.disabled = node.id !== id
  }
  document.querySelector('output').textContent = trail.join(' → ')
}
for (const b of document.querySelectorAll('[data-next]')) b.onclick = () => show(b.dataset.next)
document.querySelector('#reset').onclick = () => { trail.length = 0; show('${initial}') }
show('${initial}')
</script></html>`)
  console.log('Open ' + file)
}
