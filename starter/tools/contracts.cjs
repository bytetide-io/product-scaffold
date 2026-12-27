// Writes the TypeScript contract for the deployed api schema, described by contracts.sql.
const fs = require('node:fs')
const { views, commands } = JSON.parse(fs.readFileSync(0,'utf8'))
const types = { uuid:'string', text:'string', bool:'boolean', int4:'number', date:'string', timestamptz:'string', _text:'string[]' }
const identifier = /^[a-z][a-z_0-9]*$/
const seen = new Set()
// Views and commands share one file, so their names must differ.
function named(kind, name) {
  if (!identifier.test(name)) throw new Error('Unsupported API ' + kind + ' ' + name)
  const camel = name.replace(/_(.)/g,(_,letter) => letter.toUpperCase())
  if (seen.has(camel)) throw new Error('Two API views or commands are called ' + name)
  seen.add(camel)
  return { camel, pascal: camel[0].toUpperCase() + camel.slice(1) }
}
function mapped(owner, fields) {
  return fields.map(([key,type]) => {
    if (!Object.hasOwn(types,type) || !identifier.test(key ?? ''))
      throw new Error('Unmapped API type ' + owner + '.' + key + ' ' + type)
    return [key, types[type]]
  })
}
const guard = (value,type) => type.endsWith('[]')
  ? 'Array.isArray(' + value + ') && ' + value + '.every((item: unknown) => typeof item === "' + type.slice(0,-2) + '")'
  : 'typeof ' + value + ' === "' + type + '"'
const out = [
  '// Generated with make contracts from the api schema. Do not edit. Columns must be non-null.',
  '',
  'export type View<Row> = { path: string; parse: (data: unknown) => Row[] };',
  'export type Call<Result> = { name: string; args: object; parse: (data: unknown) => Result };'
]
for (const [view,columns] of Object.entries(views)) {
  const { camel, pascal } = named('view', view)
  const fields = mapped(view, columns)
  out.push(
    '',
    'export type ' + pascal + 'Row = {',
    ...fields.map(([key,type]) => '  ' + key + ': ' + type + ';'),
    '};',
    '',
    'export const ' + camel + ': View<' + pascal + 'Row> = {',
    '  path: "/' + view + '?select=' + fields.map(([key]) => key).join(',') + '",',
    '  parse(data) {',
    '    if (!Array.isArray(data) || !data.every(row => row &&',
    fields.map(([key,type]) => '      ' + guard('row.' + key,type)).join(' &&\n') + ')) {',
    '      throw new Error("Invalid ' + view + ' response");',
    '    }',
    '    return data;',
    '  },',
    '};')
}
for (const { name, set, result, optional, args } of commands) {
  const { camel, pascal } = named('command', name)
  const fields = mapped(name, args)
  if (set || result !== 'void' && !Object.hasOwn(types,result)) throw new Error('Unmapped API result ' + name + ' ' + result)
  const returned = result === 'void' ? 'undefined' : types[result]
  out.push(
    '',
    'export type ' + pascal + 'Args = {',
    // Arguments with a default come last in PostgreSQL.
    ...fields.map(([key,type],i) => '  ' + key + (i >= fields.length - optional ? '?' : '') + ': ' + type + ';'),
    '};',
    '',
    'export const ' + camel + ' = (args: ' + pascal + 'Args): Call<' + returned + '> => ({',
    '  name: "' + name + '",',
    '  args,',
    ...(result === 'void' ? ['  parse: () => undefined,'] : [
      '  parse(data) {',
      '    if (!(' + guard('data',returned) + ')) throw new Error("Invalid ' + name + ' response");',
      '    return data;',
      '  },']),
    '});')
}
const text = out.join('\n') + '\n'
const file = 'web/src/shared/api/generated.ts'
if (process.argv[2] === 'generate') fs.writeFileSync(file,text)
else if (fs.readFileSync(file,'utf8') !== text) throw new Error('API drift. Run make contracts and review.')
