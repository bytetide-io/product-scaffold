// Compiles SCXML to rows for the workflow schema. Never discards unsupported content.
// flatten resolves substates and parallel states here, so an item always has one stored
// state and the database only looks up one transition.
const fs = require('node:fs')
const path = require('node:path')
const sax = require(require.resolve('sax', { paths: [path.resolve(__dirname,'..','web')] }))
const ns = 'http://www.w3.org/2005/07/scxml'
function check(ok, message) {
  if (!ok) throw new Error(message)
}
function parse(xml) {
  const parser = sax.parser(true, { strictEntities: true })
  const stack = [], states = new Map(), edges = []
  const parents = new Map(), starts = new Map() // state to parent, compound state to its first substate
  const parallels = new Set() // states whose parts are all active at once
  const inside = [] // ids of the open states, outermost first
  let root
  const reject = () => { throw new Error('Unsupported XML content') }
  parser.onerror = err => { throw err }
  parser.ondoctype = parser.onsgmlDeclaration = parser.oncdata = reject
  parser.ontext = text => { if (text.trim()) reject() }
  parser.onopentag = ({name, attributes: a}) => {
    const parent = stack.at(-1)
    const fields = (...names) => {
      check(Object.keys(a).length === names.length &&
        names.every(k => /^[a-zA-Z_][a-zA-Z_0-9]{0,49}$/.test(a[k] ?? '')),
        'Expected only simple identifiers for ' + names.join(', '))
    }
    if (!parent && name === 'scxml' && !root) {
      check(a.xmlns === ns && a.version === '1.0', 'Expected SCXML 1.0 namespace')
      delete a.xmlns
      delete a.version
      fields('name', 'initial')
      root = a
    } else if (['scxml','state','parallel'].includes(parent) && ['state','parallel','final'].includes(name)) {
      check(parent !== 'parallel' || name !== 'final', 'A part of a parallel state needs steps of its own, so it cannot be final')
      if (name === 'state' && 'initial' in a) {
        fields('id','initial')
        starts.set(a.id, a.initial)
      } else fields('id')
      check(!states.has(a.id), 'Duplicate state ' + a.id)
      parents.set(a.id, inside.at(-1) ?? null)
      states.set(a.id, name === 'final')
      if (name === 'parallel') parallels.add(a.id)
      inside.push(a.id)
    } else if (['state','parallel'].includes(parent) && name === 'transition') {
      const from = inside.at(-1)
      // Nobody sends this event. It says where to go once a substate reaches a final state.
      const done = a.event === 'done.state.' + from
      if (done) check(Object.keys(a).length === 2 && 'target' in a, 'Expected only event and target')
      else fields('event','target')
      // In SCXML these names also match done.state.NAME and the interpreter's own errors.
      check(!['done','error'].includes(a.event), 'Event ' + a.event + ' is reserved in SCXML. Use a more specific name')
      check(!edges.some(e => e.from === from && e.event === a.event), 'Ambiguous transition')
      edges.push({from, ...a})
    } else reject()
    stack.push(name)
  }
  parser.onclosetag = () => {
    if (['state','parallel','final'].includes(stack.pop())) inside.pop()
  }
  parser.write(xml).close()
  check(stack.length === 0,'Unclosed SCXML')
  check(root && states.get(root.initial) === false, 'Initial state must be a non-final state')
  check(parents.get(root.initial) === null, 'Initial state must be at the top level')
  const children = id => [...parents].filter(([, parent]) => parent === id).map(([child]) => child)
  for (const id of states.keys()) {
    const first = starts.get(id)
    check(!parallels.has(id) || children(id).length > 1, 'Parallel state ' + id + ' needs at least two parts')
    check(children(id).length === 0 || first || parallels.has(id), 'State ' + id + ' has substates. Name the first one with initial')
    check(!first || (parents.get(first) === id && !states.get(first)), 'Initial state of ' + id + ' must be one of its own non-final substates')
  }
  const canFinish = id => parallels.has(id) ? children(id).every(canFinish) : children(id).some(child => states.get(child))
  for (const e of edges) {
    check(states.has(e.target), 'Missing target ' + e.target)
    check(e.from === e.target || !parallels.has(parents.get(e.from)),
      'Transition ' + e.event + ' leaves ' + e.from + ', which is active together with its neighbours. Put it on ' + parents.get(e.from))
    // An event that leaves a group belongs on the group, where every substate shares it.
    check(parents.get(e.from) === parents.get(e.target),
      'Transition ' + e.event + ' from ' + e.from + ' to ' + e.target + ' crosses a state boundary. Put it on the enclosing state')
    if (e.event.startsWith('done.'))
      check(canFinish(e.from), 'State ' + e.from + ' never finishes, because ' +
        (parallels.has(e.from) ? 'not every part has a final substate' : 'it has no final substate'))
    for (let id = parents.get(e.from); id !== null; id = parents.get(id))
      check(!edges.some(other => other.from === id && other.event === e.event),
        'Event ' + e.event + ' is accepted by both ' + e.from + ' and the enclosing ' + id)
  }
  const model = {...root, states, edges, parents, parallels, initials: new Set([root.initial, ...starts.values()])}
  return {...model, flat: flatten(model)}
}

// Every combination of innermost states an item can rest in, and where each event leads
// from there. Without parallel states a combination is just one state.
function flatten({initial, states, edges, parents, initials, parallels}) {
  const ids = [...states.keys()]
  const children = id => ids.filter(child => parents.get(child) === id)
  const path = id => id === null ? [] : [...path(parents.get(id)), id]
  const within = (combination, id) => combination.filter(leaf => path(leaf).includes(id))
  const active = combination => ids.filter(id => within(combination, id).length)
  // Entering a state continues to its first substate, or to every part of a parallel one.
  const enter = id => parallels.has(id) ? children(id).flatMap(enter)
    : children(id).length ? enter(children(id).find(child => initials.has(child))) : [id]
  const finished = (combination, id) => parallels.has(id) ? children(id).every(part => finished(combination, part))
    : children(id).some(child => states.get(child) && combination.includes(child))
  const follow = (combination, e) => {
    const left = within(combination, e.from)
    const next = [...combination.filter(leaf => !left.includes(leaf)), ...enter(e.target)]
    return ids.filter(id => next.includes(id))
  }
  // A finished state goes where its done event leads, which can finish the state around it.
  const seen = new Set()
  function settle(combination) {
    for (const id of active(combination)) seen.add(id)
    const done = edges.find(e => e.event.startsWith('done.') &&
      within(combination, e.from).length && finished(combination, e.from))
    return done ? settle(follow(combination, done)) : combination
  }
  const name = combination => combination.join('+')
  const start = settle(enter(initial))
  const reached = new Map([[name(start), start]]), transitions = []
  const ends = combination => combination.length === 1 && states.get(combination[0]) && !parents.get(combination[0])
  for (const [from, combination] of reached) { // grows while it runs
    const accepted = edges.filter(e => !e.event.startsWith('done.') && within(combination, e.from).length)
    for (const event of new Set(accepted.map(e => e.event))) {
      // Several parallel parts can react to one event. They never overlap, so their order does not matter.
      const next = settle(accepted.filter(e => e.event === event).reduce((at, e) => follow(at, e), combination))
      transitions.push({from, event, to: name(next)})
      reached.set(name(next), next)
    }
    check(reached.size <= 500, 'The parallel states allow more than 500 combinations. Split them into separate workflows')
    check(accepted.length || ends(combination),
      'Nothing follows ' + from + '. Give it an event, say where the state around it leads when it finishes, or make it final')
  }
  for (const id of ids) check(seen.has(id), 'State ' + id + ' can never be reached')
  const order = combination => combination.map(id => String(ids.indexOf(id)).padStart(6, '0')).join()
  return {
    // Only a final state at the top ends the workflow. The state around another one may still accept events.
    states: [...reached.values()].sort((a, b) => order(a) < order(b) ? -1 : 1).map(combination =>
      ({id: name(combination), active: active(combination), start: name(combination) === name(start), final: ends(combination)})),
    transitions
  }
}

function generate(file, mode) {
  const {name, initial, states, edges, parents, parallels, initials, flat} = parse(fs.readFileSync('charts/' + file,'utf8'))
  const version = file.slice(name.length + 1, -6)
  check(file === name + '-' + version + '.scxml' && /^(0|[1-9]\d{0,5})\.(0|[1-9]\d{0,5})\.(0|[1-9]\d{0,5})$/.test(version), 'Use NAME-X.Y.Z.scxml')
  const base = file.slice(0,-6)
  const change = 'chart_' + base.replace(/[.-]/g,'_')
  const q = value => "'" + value + "'"
  const key = q(name) + ', ' + q(version)
  const where = '(workflow, version) = (' + key + ')'
  const values = rows => rows.length ? 'VALUES\n  ' + rows.map(row => '(' + row.join(', ') + ')').join(',\n  ') : null
  const stateSQL = values(flat.states.map(s => [key, q(s.id), 'ARRAY[' + s.active.map(q).join(',') + ']', s.start, s.final]))
  const edgeSQL = values(flat.transitions.map(t => [key, q(t.from), q(t.event), q(version), q(t.to)]))
  const lines = ['# ' + base, '', 'Generated from [' + file + '](' + file + ').', '', '```mermaid','stateDiagram-v2']
  const children = parent => [...states].filter(([id]) => parents.get(id) === parent)
  function diagram(first, indent, level) {
    for (const [id] of level) {
      const inner = children(id)
      lines.push(indent + 'state "' + id + '" as s_' + id + (inner.length ? ' {' : ''))
      if (parallels.has(id)) inner.forEach((part, i) => {
        if (i) lines.push(indent + '    --')
        diagram(part[0], indent + '    ', [part])
      })
      else if (inner.length) diagram(inner.find(([child]) => initials.has(child))[0], indent + '    ', inner)
      if (inner.length) lines.push(indent + '}')
    }
    lines.push(indent + '[*] --> s_' + first)
    for (const e of edges) if (level.some(([id]) => id === e.from)) lines.push(indent + 's_' + e.from + ' --> s_' + e.target + ' : ' + e.event)
    for (const [id, final] of level) if (final) lines.push(indent + 's_' + id + ' --> [*]')
  }
  diagram(initial, '    ', children(null))
  lines.push('```','')
  if (mode === 'preview') return require('./preview.cjs')(base, {states, edges, parents, parallels, initials, flat})
  if (mode === 'validate') return
  function emit(dest, value, immutable = false) {
    const old = fs.existsSync(dest) ? fs.readFileSync(dest,'utf8') : null
    if (old === value) return
    check(mode === 'generate' && !(immutable && old !== null), 'Stale or missing ' + dest + '. Generate files or bump chart version.')
    fs.writeFileSync(dest,value)
  }
  const header = '-- Generated from charts/' + file + '\nBEGIN;\n'
  // Upgrades to another version are added later, by the migration that moves the items.
  const verify = [
    ['state', 'workflow, version, state, active, is_start, is_final', where, stateSQL],
    ['transition', 'workflow, version, from_state, event, to_version, to_state', where + ' AND to_version = version', edgeSQL]
  ].map(([table, columns, filter, expected]) =>
    'WITH actual AS (SELECT ' + columns + ' FROM workflow.' + table + ' WHERE ' + filter + '), expected AS (' +
      (expected ?? 'SELECT * FROM actual WHERE false') + ')\n' +
    'SELECT 1 / (NOT EXISTS ((TABLE actual EXCEPT TABLE expected) UNION ALL (TABLE expected EXCEPT TABLE actual)))::int;\n').join('')
  emit('database/deploy/' + change + '.sql',header + 'SET LOCAL ROLE app_owner;\n' +
    'INSERT INTO workflow.chart(workflow, version) VALUES (' + key + ');\n' +
    'INSERT INTO workflow.state(workflow, version, state, active, is_start, is_final) ' + stateSQL + ';\n' +
    (edgeSQL ? 'INSERT INTO workflow.transition(workflow, version, from_state, event, to_version, to_state) ' + edgeSQL + ';\n' : '') +
    'COMMIT;\n',true)
  emit('database/revert/' + change + '.sql',header + 'SET LOCAL ROLE app_owner;\n' +
    '-- Foreign keys refuse this while an item, its history or an upgrade uses the version.\n' +
    'DELETE FROM workflow.transition WHERE ' + where + ' AND to_version = version;\n' +
    'DELETE FROM workflow.state WHERE ' + where + ';\n' +
    'DELETE FROM workflow.chart WHERE ' + where + ';\nCOMMIT;\n',true)
  emit('database/verify/' + change + '.sql',header + verify + 'ROLLBACK;\n',true)
  if (!fs.readFileSync('database/sqitch.plan','utf8').split('\n').some(l => l.startsWith(change + ' '))) {
    check(mode === 'generate','Missing plan entry ' + change)
    console.log('Append Sqitch plan entry for ' + change + ' with the appropriate dependencies.')
  }
  emit('charts/' + base + '.md',lines.join('\n'))
  emit('charts/' + base + '.sql',header + verify + 'ROLLBACK;\n')
}

if (require.main === module) {
  const mode = process.argv[2]
  check(['generate','check','validate','preview'].includes(mode),'Choose generate, check, validate or preview')
  const files = fs.readdirSync('charts').filter(f => f.endsWith('.scxml')).sort()
  check(files.length,'Missing SCXML')
  for (const file of files) generate(file, mode)
  if (mode === 'check') {
    for (const file of fs.readdirSync('charts').filter(f => /\.(md|sql)$/.test(f)))
      check(files.includes(file.replace(/\.(md|sql)$/,'.scxml')), 'Orphan artifact ' + file)
  }
}
module.exports = parse
