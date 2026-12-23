// Flat, deterministic SCXML only. Never discard unsupported executable content.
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
  let root, current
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
    } else if (parent === 'scxml' && ['state','final'].includes(name)) {
      fields('id')
      check(!states.has(a.id), 'Duplicate state ' + a.id)
      current = a.id
      states.set(current, name === 'final')
    } else if (parent === 'state' && name === 'transition') {
      fields('event','target')
      check(!edges.some(e => e.from === current && e.event === a.event), 'Ambiguous transition')
      edges.push({from: current, ...a})
    } else reject()
    stack.push(name)
  }
  parser.onclosetag = () => stack.pop()
  parser.write(xml).close()
  check(stack.length === 0,'Unclosed SCXML')
  check(root && states.get(root.initial) === false, 'Initial state must be a non-final state')
  for (const e of edges) check(states.has(e.target), 'Missing target ' + e.target)
  return {...root, states, edges}
}

function generate(file, mode) {
  const {name, initial, states, edges} = parse(fs.readFileSync('charts/' + file,'utf8'))
  const version = file.slice(name.length + 1, -6)
  check(file === name + '-' + version + '.scxml' && /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$/.test(version), 'Use NAME-X.Y.Z.scxml')
  const base = file.slice(0,-6)
  const change = 'chart_' + base.replace(/[.-]/g,'_')
  const legacy = base === 'approval-1.0.0'
  const where = "name = '" + name + "' AND version = fsm.to_semver('" + version + "')"
  const lookup = '(SELECT id FROM fsm.statechart WHERE ' + where + ')'
  const rows = [...states].map(([id,final]) => "('" + id + "'," + (id === initial) + ',' + final + ')')
  const links = edges.map(e => "('" + [e.from,e.event,e.target].join("','") + "')")
  const stateSQL = 'VALUES ' + rows.join(', ')
  const edgeSQL = links.length ? 'VALUES ' + links.join(', ') : 'SELECT NULL::text, NULL::text, NULL::text WHERE false'
  const lines = ['# ' + base, '', 'Generated from [' + file + '](' + file + ').', '', '```mermaid','stateDiagram-v2']
  for (const id of states.keys()) lines.push('    state "' + id + '" as s_' + id)
  lines.push('    [*] --> s_' + initial)
  for (const e of edges) lines.push('    s_' + e.from + ' --> s_' + e.target + ' : ' + e.event)
  for (const [id,final] of states) if (final) lines.push('    s_' + id + ' --> [*]')
  lines.push('```','')
  if (mode === 'preview') return require('./preview.cjs')(base, initial, states, edges)
  if (mode === 'validate') return
  function emit(dest, value, immutable = false) {
    const old = fs.existsSync(dest) ? fs.readFileSync(dest,'utf8') : null
    if (old === value) return
    check(mode === 'generate' && !(immutable && old !== null), 'Stale or missing ' + dest + '. Generate files or bump chart version.')
    fs.writeFileSync(dest,value)
  }
  const header = '-- Generated from charts/' + file + '\nBEGIN;\n'
  const assertions = [
    'SELECT id, is_initial, is_final FROM fsm.state WHERE statechart_id = ' + lookup +
      ' AND parent_id IS NULL AND cardinality(on_entry) = 0 AND cardinality(on_exit) = 0',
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
      'INSERT INTO fsm.state(statechart_id,id,name,is_initial,is_final) SELECT ' + lookup + ',s.id,s.id,s.i,s.f FROM (' + stateSQL + ') s(id,i,f);\n' +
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
