// Input maps each deployed API view to its ordered columns, supplied by psql.
const fs = require('node:fs')
const views = JSON.parse(fs.readFileSync(0,'utf8'))
const types = { uuid:'string', text:'string', bool:'boolean', int4:'number', _text:'string[]' }
const identifier = /^[a-z][a-z_0-9]*$/
const out = ['// Generated with make contracts from the views in the api schema. Columns must be non-null.']
for (const [view,columns] of Object.entries(views)) {
  if (!identifier.test(view)) throw new Error('Unsupported API view ' + view)
  const camel = view.replace(/_(.)/g,(_,letter) => letter.toUpperCase())
  const name = camel[0].toUpperCase() + camel.slice(1)
  const fields = columns.map(([key,type]) => {
    if (!Object.hasOwn(types,type) || !identifier.test(key))
      throw new Error('Unmapped API column ' + view + '.' + key + ' ' + type)
    return [key, types[type]]
  })
  const guard = ([key,type]) => type.endsWith('[]')
    ? 'Array.isArray(row.' + key + ') && row.' + key + '.every((item: unknown) => typeof item === "' + type.slice(0,-2) + '")'
    : 'typeof row.' + key + ' === "' + type + '"'
  out.push(
    '',
    'export type ' + name + 'Row = {',
    ...fields.map(([key,type]) => '  ' + key + ': ' + type + ';'),
    '};',
    '',
    'export const ' + camel + 'Path = "/' + view + '?select=' + fields.map(([key]) => key).join(',') + '";',
    '',
    'export function parse' + name + '(rows: unknown): ' + name + 'Row[] {',
    '  if (!Array.isArray(rows) || !rows.every(row => row &&',
    fields.map(field => '    ' + guard(field)).join(' &&\n') + ')) {',
    '    throw new Error("Invalid ' + view + ' response");',
    '  }',
    '  return rows;',
    '}')
}
const text = out.join('\n') + '\n'
const file = 'web/src/api.generated.ts'
if (process.argv[2] === 'generate') fs.writeFileSync(file,text)
else if (fs.readFileSync(file,'utf8') !== text) throw new Error('API drift. Run make contracts and review.')
