const assert = require('node:assert/strict')
const test = require('node:test')
const fs = require('node:fs')
const parse = require('./charts.cjs')
const xml = fs.readFileSync('charts/approval-1.0.0.scxml','utf8')
test('approval is flat and deterministic', () => {
  assert.deepEqual(parse(xml).edges,[{from:'pending',event:'approve',target:'approved'}])
})
for (const [name,bad] of Object.entries({
  unknown: xml.replace('target="approved"', 'target="lost"'),
  guard: xml.replace('event=', 'cond="false" event='),
  'substates without a first one': xml.replace('</state>','<state id="other"/></state>'),
  parallel: xml.replace('<state id="pending">','<parallel id="both"/><state id="pending">'),
  'done event of a state without substates': xml.replace('event="approve"','event="done.state.pending"'),
  duplicate: xml.replace('</state>','<transition event="approve" target="pending"/></state>'),
  malformed: xml.slice(0,-5),
  finalInitial: xml.replace('initial="pending"', 'initial="approved"'),
  doctype: '<!DOCTYPE scxml>' + xml
})) test('reject ' + name, () => assert.throws(() => parse(bad)))

const nested = `<scxml xmlns="http://www.w3.org/2005/07/scxml" version="1.0" name="approval" initial="review">
  <state id="review" initial="checking">
    <transition event="withdraw" target="withdrawn"/>
    <transition event="done.state.review" target="approved"/>
    <state id="checking"><transition event="pass" target="signing"/></state>
    <state id="signing">
      <transition event="return" target="checking"/>
      <transition event="sign" target="signed"/>
    </state>
    <final id="signed"/>
  </state>
  <final id="approved"/>
  <final id="withdrawn"/>
</scxml>`
test('substates keep their parent and first state', () => {
  const {parents, initials} = parse(nested)
  assert.deepEqual([...parents], [['review',null],['checking','review'],['signing','review'],['signed','review'],['approved',null],['withdrawn',null]])
  assert.deepEqual([...initials], ['review','checking'])
})
const moves = ({flat}) => flat.transitions.map(t => t.from + ' ' + t.event + ' ' + t.to)
test('an item rests in the innermost states and each event leads to the next one', () => {
  const chart = parse(nested)
  assert.deepEqual(chart.flat.states, [
    {id:'checking',path:['review','checking'],start:true,final:false},
    {id:'signing',path:['review','signing'],start:false,final:false},
    {id:'approved',path:['approved'],start:false,final:true},
    {id:'withdrawn',path:['withdrawn'],start:false,final:true}
  ])
  assert.deepEqual(moves(chart), ['checking withdraw withdrawn','checking pass signing',
    'signing withdraw withdrawn','signing return checking','signing sign approved'])
})
const deep = nested.replace(/<state id="signing">[^]*?<\/state>/, `<state id="signing" initial="first">
      <transition event="done.state.signing" target="signed"/>
      <state id="first"><transition event="sign" target="last"/></state>
      <final id="last"/>
    </state>`)
test('finishing a substate can finish the states around it', () => {
  assert.deepEqual(moves(parse(deep)), ['checking withdraw withdrawn','checking pass first',
    'first withdraw withdrawn','first sign approved'])
})
test('a finished substate that nothing follows still accepts events of the state around it', () => {
  const {flat} = parse(nested.replace('<transition event="done.state.review" target="approved"/>','').replace('<final id="approved"/>',''))
  assert.deepEqual(flat.states.find(s => s.id === 'signed'), {id:'signed',path:['review','signed'],start:false,final:false})
  assert.ok(flat.transitions.some(t => t.from === 'signed' && t.event === 'withdraw'))
})
for (const [name,bad,message] of [
  ['a transition out of the enclosing state', nested.replace('event="sign" target="signed"','event="sign" target="approved"'), /crosses a state boundary/],
  ['a transition into another state', nested.replace('event="withdraw" target="withdrawn"','event="withdraw" target="signing"'), /crosses a state boundary/],
  ['a first substate from elsewhere', nested.replace('initial="checking"','initial="approved"'), /one of its own/],
  ['a final first substate', nested.replace('initial="checking"','initial="signed"'), /one of its own/],
  ['a chart that starts in a substate', nested.replace('initial="review"','initial="checking"'), /top level/],
  ['one event on two levels', nested.replace('event="pass"','event="withdraw"'), /accepted by both/],
  ['a done event nobody sends', nested.replace('<final id="signed"/>','<state id="signed"/>'), /never finishes/],
  ['an event name SCXML reserves for finished states', nested.replace('event="pass"','event="done"'), /reserved in SCXML/],
  ['an event name SCXML reserves for errors', nested.replace('event="pass"','event="error"'), /reserved in SCXML/],
  ['a state no event leads to', nested.replace('<final id="withdrawn"/>','<final id="withdrawn"/><final id="lost"/>'), /lost can never be reached/],
  ['a final substate no event leads to', nested.replace('<final id="signed"/>','<final id="signed"/><final id="lost"/>'), /lost can never be reached/],
  ['a finished state that leads nowhere', nested.replace('<transition event="done.state.review" target="approved"/>','')
    .replace('<transition event="withdraw" target="withdrawn"/>',''), /can never be reached|Nothing follows/],
  ['a step that can no longer be reached', deep.replace('<transition event="done.state.signing" target="signed"/>',''), /can never be reached/],
  ['another state\'s done event', nested.replace('event="pass"','event="done.state.review"'), /simple identifiers/],
]) test('reject ' + name, () => assert.throws(() => parse(bad), message))

const {execFileSync} = require('node:child_process')
const path = require('node:path')
test('generate a new version and reject drift', t => {
  const cwd = fs.mkdtempSync(path.resolve('.chart-test-'))
  t.after(() => fs.rmSync(cwd, {recursive:true,force:true}))
  for (const dir of ['charts','database/deploy','database/revert','database/verify'])
    fs.mkdirSync(path.join(cwd,dir),{recursive:true})
  const src = path.join(cwd,'charts/approval-2.0.0.scxml')
  fs.writeFileSync(src,xml)
  fs.writeFileSync(path.join(cwd,'database/sqitch.plan'),'chart_approval_2_0_0 [delivery]\n')
  const run = mode => execFileSync(process.execPath,[path.resolve('tools/charts.cjs'),mode],{cwd,stdio:'pipe'})
  run('generate')
  run('check')
  run('preview')
  const html = fs.readFileSync(path.join(cwd,'.chart-preview/approval-2.0.0.html'),'utf8')
  assert.match(html,/data-next="approved"/)
  assert.match(html,/show\('pending'\)/)
  fs.writeFileSync(path.join(cwd,'charts/approval-3.0.0.scxml'),nested)
  fs.appendFileSync(path.join(cwd,'database/sqitch.plan'),'chart_approval_3_0_0 [delivery]\n')
  run('generate')
  run('check')
  run('preview')
  const sql = fs.readFileSync(path.join(cwd,'database/deploy/chart_approval_3_0_0.sql'),'utf8')
  assert.match(sql,/'checking', ARRAY\['review','checking'\], true, false/)
  assert.match(sql,/'signing', 'sign', '3.0.0', 'approved'/)
  assert.match(fs.readFileSync(path.join(cwd,'charts/approval-3.0.0.md'),'utf8'),
    / {4}state "review" as s_review \{\n {8}state "checking" as s_checking\n[^}]*\[\*\] --> s_checking\n/)
  const deploy = path.join(cwd,'database/deploy/chart_approval_2_0_0.sql')
  const before = fs.readFileSync(deploy,'utf8')
  assert.match(before,/VALUES \('approval', '2.0.0'\)/)
  fs.writeFileSync(src,xml.replace('event="approve"','event="confirm"'))
  assert.throws(() => run('check'))
  assert.throws(() => run('generate'))
  assert.equal(fs.readFileSync(deploy,'utf8'),before)
})
