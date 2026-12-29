// Deterministic SCXML with nested states. Never discard unsupported content.
// Parallel states are refused, so an item is always in one innermost state.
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
    } else if (['scxml','state'].includes(parent) && ['state','final'].includes(name)) {
      if (name === 'state' && 'initial' in a) {
        fields('id','initial')
        starts.set(a.id, a.initial)
      } else fields('id')
      check(!states.has(a.id), 'Duplicate state ' + a.id)
      parents.set(a.id, inside.at(-1) ?? null)
      states.set(a.id, name === 'final')
      inside.push(a.id)
    } else if (parent === 'state' && name === 'transition') {
      const from = inside.at(-1)
      // The engine sends this event itself once a substate reaches a final state.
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
    if (['state','final'].includes(stack.pop())) inside.pop()
  }
  parser.write(xml).close()
  check(stack.length === 0,'Unclosed SCXML')
  check(root && states.get(root.initial) === false, 'Initial state must be a non-final state')
  check(parents.get(root.initial) === null, 'Initial state must be at the top level')
  const children = id => [...parents].filter(([, parent]) => parent === id).map(([child]) => child)
  for (const id of states.keys()) {
    const first = starts.get(id)
    check(children(id).length === 0 || first, 'State ' + id + ' has substates. Name the first one with initial')
    check(!first || (parents.get(first) === id && !states.get(first)), 'Initial state of ' + id + ' must be one of its own non-final substates')
  }
  const within = (id, outer) => id !== null && (id === outer || within(parents.get(id), outer))
  for (const e of edges) {
    check(states.has(e.target), 'Missing target ' + e.target)
    // The engine leaves and enters whole levels, so both ends must share a parent.
    check(parents.get(e.from) === parents.get(e.target),
      'Transition ' + e.event + ' from ' + e.from + ' to ' + e.target + ' crosses a state boundary. Put it on the enclosing state')
    if (e.event.startsWith('done.')) {
      check(children(e.from).some(id => states.get(id)), 'State ' + e.from + ' never finishes, because it has no final substate')
      // The engine would finish the outer state together with a substate that nothing leaves.
      for (const child of children(e.from))
        check(edges.some(other => other.from === child) || ![...states].some(([id, final]) => final && id !== child && within(id, child)),
          'State ' + child + ' has a final substate but no transition out, so ' + e.from + ' would finish too early. Add a transition to ' + child)
    }
    for (let id = parents.get(e.from); id !== null; id = parents.get(id))
      check(!edges.some(other => other.from === id && other.event === e.event),
        'Event ' + e.event + ' is accepted by both ' + e.from + ' and the enclosing ' + id)
  }
  return {...root, states, edges, parents, initials: new Set([root.initial, ...starts.values()])}
}

function generate(file, mode) {
  const {name, initial, states, edges, parents, initials} = parse(fs.readFileSync('charts/' + file,'utf8'))
  const version = file.slice(name.length + 1, -6)
  check(file === name + '-' + version + '.scxml' && /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$/.test(version), 'Use NAME-X.Y.Z.scxml')
  const base = file.slice(0,-6)
  const change = 'chart_' + base.replace(/[.-]/g,'_')
  const legacy = base === 'approval-1.0.0'
  const where = "name = '" + name + "' AND version = fsm.to_semver('" + version + "')"
  const lookup = '(SELECT id FROM fsm.statechart WHERE ' + where + ')'
  const nested = [...parents.values()].some(Boolean)
  const parentSQL = id => parents.get(id) ? "'" + parents.get(id) + "'" : 'NULL::text'
  // Flat charts keep the SQL they shipped with, because deployed migrations never change.
  const row = id => "('" + id + "'," + initials.has(id) + ',' + states.get(id) + (nested ? ',' + parentSQL(id) : '') + ')'
  const rows = [...states.keys()].map(row)
  const depth = id => parents.get(id) ? 1 + depth(parents.get(id)) : 0
  const levels = []
  for (const id of states.keys()) (levels[depth(id)] ??= []).push(row(id))
  const links = edges.map(e => "('" + [e.from,e.event,e.target].join("','") + "')")
  const stateSQL = 'VALUES ' + rows.join(', ')
  const edgeSQL = links.length ? 'VALUES ' + links.join(', ') : 'SELECT NULL::text, NULL::text, NULL::text WHERE false'
  const lines = ['# ' + base, '', 'Generated from [' + file + '](' + file + ').', '', '```mermaid','stateDiagram-v2']
  function diagram(parent, first, indent) {
    const level = [...states].filter(([id]) => parents.get(id) === parent)
    for (const [id] of level) {
      const start = [...states.keys()].find(child => parents.get(child) === id && initials.has(child))
      lines.push(indent + 'state "' + id + '" as s_' + id + (start ? ' {' : ''))
      if (start) {
        diagram(id, start, indent + '    ')
        lines.push(indent + '}')
      }
    }
    lines.push(indent + '[*] --> s_' + first)
    for (const e of edges) if (parents.get(e.from) === parent) lines.push(indent + 's_' + e.from + ' --> s_' + e.target + ' : ' + e.event)
    for (const [id, final] of level) if (final) lines.push(indent + 's_' + id + ' --> [*]')
  }
  diagram(null, initial, '    ')
  lines.push('```','')
  if (mode === 'preview') return require('./preview.cjs')(base, {initial, states, edges, parents, initials})
  if (mode === 'validate') return
  function emit(dest, value, immutable = false) {
    const old = fs.existsSync(dest) ? fs.readFileSync(dest,'utf8') : null
    if (old === value) return
    check(mode === 'generate' && !(immutable && old !== null), 'Stale or missing ' + dest + '. Generate files or bump chart version.')
    fs.writeFileSync(dest,value)
  }
  const header = '-- Generated from charts/' + file + '\nBEGIN;\n'
  const assertions = [
    'SELECT id, is_initial, is_final' + (nested ? ', parent_id' : '') + ' FROM fsm.state WHERE statechart_id = ' + lookup +
      (nested ? '' : ' AND parent_id IS NULL') + ' AND cardinality(on_entry) = 0 AND cardinality(on_exit) = 0',
    'SELECT source_state, event, target_state FROM fsm.transition WHERE statechart_id = ' + lookup
  ]
  const verify = [stateSQL,edgeSQL].map((expected,i) =>
    'WITH actual AS (' + assertions[i] + '), expected AS (' + expected + ')\n' +
    'SELECT 1 / (NOT EXISTS ((TABLE actual EXCEPT TABLE expected) UNION ALL (TABLE expected EXCEPT TABLE actual)))::int;\n').join('')
  const count = 'SELECT 1 / (count(*) = ' + states.size + ')::int FROM fsm.state WHERE statechart_id = ' + lookup + ';\n'
  // 1.0.0 already shipped as hand-written SQL. Verify it without replaying it.
  if (!legacy) {
    emit('database/deploy/' + change + '.sql',header +
      "INSERT INTO fsm.statechart(name,version) VALUES ('" + name + "',fsm.to_semver('" + version + "'));\n" +
      (nested
        // Parents first, because the engine looks them up while inserting a substate.
        ? levels.map(level => 'INSERT INTO fsm.state(statechart_id,id,name,is_initial,is_final,parent_id) SELECT ' + lookup +
          ',s.id,s.id,s.i,s.f,s.p FROM (VALUES ' + level.join(', ') + ') s(id,i,f,p);\n').join('')
        : 'INSERT INTO fsm.state(statechart_id,id,name,is_initial,is_final) SELECT ' + lookup + ',s.id,s.id,s.i,s.f FROM (' + stateSQL + ') s(id,i,f);\n') +
      'INSERT INTO fsm.transition(statechart_id,source_state,event,target_state) SELECT ' + lookup + ',e.* FROM (' + edgeSQL + ') e;\nCOMMIT;\n',true)
    emit('database/revert/' + change + '.sql',header +
      '-- Block new machine references before checking for live machines.\n' +
      'SELECT id FROM fsm.statechart WHERE ' + where + ' FOR UPDATE;\n' +
      'DO $$ BEGIN\n' +
      '  IF EXISTS (SELECT FROM fsm.state_machine WHERE statechart_id = ' + lookup + ') THEN\n' +
      "    RAISE EXCEPTION 'cannot revert chart with live machines';\n" +
      '  END IF;\nEND $$;\n' +
      'DELETE FROM fsm.statechart WHERE ' + where + ';\nCOMMIT;\n',true)
    emit('database/verify/' + change + '.sql',header + count + verify + 'ROLLBACK;\n',true)
    if (!fs.readFileSync('database/sqitch.plan','utf8').split('\n').some(l => l.startsWith(change + ' '))) {
      check(mode === 'generate','Missing plan entry ' + change)
      console.log('Append Sqitch plan entry for ' + change + ' with the appropriate dependencies.')
    }
  }
  emit('charts/' + base + '.md',lines.join('\n'))
  emit('charts/' + base + '.sql',header + count + verify + 'ROLLBACK;\n')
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
