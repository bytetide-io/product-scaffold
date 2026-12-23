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
