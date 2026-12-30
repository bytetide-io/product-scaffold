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
  'a parallel state without parts': xml.replace('<state id="pending">','<parallel id="both"/><state id="pending">'),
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
    {id:'checking',active:['review','checking'],start:true,final:false},
    {id:'signing',active:['review','signing'],start:false,final:false},
    {id:'approved',active:['approved'],start:false,final:true},
    {id:'withdrawn',active:['withdrawn'],start:false,final:true}
  ])
  assert.deepEqual(moves(chart), ['checking withdraw withdrawn','checking pass signing',
    'signing withdraw withdrawn','signing return checking','signing sign approved'])
})
const parallel = `<scxml xmlns="http://www.w3.org/2005/07/scxml" version="1.0" name="approval" initial="checks">
  <parallel id="checks">
    <transition event="withdraw" target="withdrawn"/>
    <transition event="done.state.checks" target="approved"/>
    <state id="legal" initial="legal_open">
      <state id="legal_open"><transition event="legal_pass" target="legal_done"/><transition event="change" target="legal_open"/></state>
      <final id="legal_done"/>
    </state>
    <state id="finance" initial="finance_open">
      <state id="finance_open"><transition event="finance_check" target="finance_ready"/></state>
      <state id="finance_ready">
        <transition event="finance_pass" target="finance_done"/><transition event="change" target="finance_open"/>
      </state>
      <final id="finance_done"/>
    </state>
  </parallel>
  <final id="approved"/>
  <final id="withdrawn"/>
</scxml>`
test('parallel parts move independently and finish together', () => {
  const chart = parse(parallel)
  const next = new Map(chart.flat.transitions.map(t => [t.from + ' ' + t.event, t.to]))
  const send = (...events) => events.reduce((at, event) => next.get(at + ' ' + event), chart.flat.states.find(s => s.start).id)
  assert.equal(send(), 'legal_open+finance_open')
  assert.deepEqual(chart.flat.states[0].active, ['checks','legal','legal_open','finance','finance_open'])
  assert.equal(send('legal_pass'), 'legal_done+finance_open')
  assert.equal(send('legal_pass','legal_pass'), undefined, 'a finished part accepts nothing')
  assert.equal(send('legal_pass','finance_check','finance_pass'), 'approved')
  assert.equal(send('finance_check','finance_pass','legal_pass'), 'approved', 'in any order')
  assert.equal(send('finance_check','change'), 'legal_open+finance_open', 'one event reaches every part that accepts it')
  assert.equal(send('legal_pass','withdraw'), 'withdrawn', 'an event of the whole leaves every part')
  assert.equal(chart.flat.states.length, 7)
})
test('parallel states can sit inside a part of another one', () => {
  const inner = '<parallel id="inner"><state id="a" initial="a1"><state id="a1"><transition event="a" target="a2"/></state><final id="a2"/></state>' +
    '<state id="b" initial="b1"><state id="b1"><transition event="b" target="b2"/></state><final id="b2"/></state></parallel>'
  const chart = parse(parallel.replace('<state id="legal_open">','<state id="legal_open"><transition event="done.state.legal_open" target="legal_done"/>')
    .replace(/<state id="legal_open">[^]*?<\/state>/, inner.replace('<parallel id="inner">','<parallel id="legal_open"><transition event="done.state.legal_open" target="legal_done"/>')))
  const next = new Map(chart.flat.transitions.map(t => [t.from + ' ' + t.event, t.to]))
  assert.equal(next.get('a1+b2+finance_open a'), 'legal_done+finance_open')
  assert.equal(next.get('a1+b2+finance_done a'), 'approved')
})
test('refuse parallel states with too many combinations', () => {
  const part = n => `<state id="p${n}" initial="p${n}_0">` + [0,1,2,3,4].map(i =>
    `<state id="p${n}_${i}"><transition event="e${n}" target="p${n}_${(i + 1) % 5}"/></state>`).join('') + '</state>'
  assert.throws(() => parse(parallel.replace('</parallel>', [1,2,3,4].map(part).join('') + '</parallel>')
    .replace('<transition event="done.state.checks" target="approved"/>','').replace('<final id="approved"/>','')), /more than 500 combinations/)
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
  assert.deepEqual(flat.states.find(s => s.id === 'signed'), {id:'signed',active:['review','signed'],start:false,final:false})
  assert.ok(flat.transitions.some(t => t.from === 'signed' && t.event === 'withdraw'))
})
for (const [name,bad,message] of [
  ['a transition from one parallel part to another', parallel.replace('<state id="legal" initial="legal_open">','<state id="legal" initial="legal_open"><transition event="skip" target="finance"/>'), /active together with its neighbours/],
  ['a part that restarts itself', parallel.replace('<state id="legal" initial="legal_open">','<state id="legal" initial="legal_open"><transition event="reset" target="legal"/>'), /active together with its neighbours/],
  ['a parallel state with one part', parallel.replace(/<state id="finance"[^]*?<final id="finance_done"\/>\s*<\/state>/,''), /at least two parts/],
  ['a parallel state that waits for a part without an end', parallel.replace('<final id="finance_done"/>','<state id="finance_done"/>'), /never finishes/],
  ['a final part', parallel.replace('</parallel>','<final id="x"/></parallel>'), /cannot be final/],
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
  assert.match(html,/data-event="approve">approve → approved/)
  assert.match(html,/"start":"pending"/)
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
  fs.writeFileSync(path.join(cwd,'charts/approval-4.0.0.scxml'),parallel)
  fs.appendFileSync(path.join(cwd,'database/sqitch.plan'),'chart_approval_4_0_0 [delivery]\n')
  run('generate')
  run('check')
  assert.match(fs.readFileSync(path.join(cwd,'database/deploy/chart_approval_4_0_0.sql'),'utf8'),
    /'legal_done\+finance_open', ARRAY\['checks','legal','legal_done','finance','finance_open'\], false, false/)
  assert.match(fs.readFileSync(path.join(cwd,'charts/approval-4.0.0.md'),'utf8'),
    /"checks" as s_checks \{\n {8}state "legal" as s_legal \{\n[^]*\[\*\] --> s_legal\n {8}--\n {8}state "finance" as s_finance \{\n[^]*\[\*\] --> s_finance\n {4}\}\n/)
  const deploy = path.join(cwd,'database/deploy/chart_approval_2_0_0.sql')
  const before = fs.readFileSync(deploy,'utf8')
  assert.match(before,/VALUES \('approval', '2.0.0'\)/)
  fs.writeFileSync(src,xml.replace('event="approve"','event="confirm"'))
  assert.throws(() => run('check'))
  assert.throws(() => run('generate'))
  assert.equal(fs.readFileSync(deploy,'utf8'),before)
})
