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
  nested: xml.replace('</state>','<state id="other"/></state>'),
  duplicate: xml.replace('</state>','<transition event="approve" target="pending"/></state>'),
  malformed: xml.slice(0,-5),
  finalInitial: xml.replace('initial="pending"', 'initial="approved"'),
  doctype: '<!DOCTYPE scxml>' + xml
})) test('reject ' + name, () => assert.throws(() => parse(bad)))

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
  const deploy = path.join(cwd,'database/deploy/chart_approval_2_0_0.sql')
  const before = fs.readFileSync(deploy,'utf8')
  assert.match(before,/fsm.to_semver\('2.0.0'\)/)
  fs.writeFileSync(src,xml.replace('event="approve"','event="confirm"'))
  assert.throws(() => run('check'))
  assert.throws(() => run('generate'))
  assert.equal(fs.readFileSync(deploy,'utf8'),before)
})
