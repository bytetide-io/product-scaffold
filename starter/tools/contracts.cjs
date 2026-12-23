// Input is the deployed view's ordered column metadata, supplied by psql.
const fs = require('node:fs')
const columns = JSON.parse(fs.readFileSync(0,'utf8'))
const types = { uuid:'string', text:'string', bool:'boolean', int4:'number' }
const fields = columns.map(([name,type]) => {
  if (!Object.hasOwn(types,type) || !/^[a-z_][a-z_0-9]*$/.test(name))
    throw new Error('Unmapped API column ' + name + ' ' + type)
  return [name, types[type]]
})
const out = [
  '// Generated with make contracts from api.approvals. The sample requires non-null fields.',
  'export type Approval = {',
  ...fields.map(([key,type]) => '  ' + key + ': ' + type + ';'),
  '};',
  '',
  'export const selection = "' + fields.map(([key]) => key).join(',') + '";',
  '',
  'export function parseApprovals(rows: unknown): Approval[] {',
  '  if (!Array.isArray(rows) || !rows.every(row => row &&',
  fields.map(([key,type]) => '    typeof row.' + key + ' === "' + type + '"').join(' &&\n') + ')) {',
  '    throw new Error("Invalid approval response");',
  '  }',
  '  return rows;',
  '}',''
].join('\n')
const file = 'web/src/approvals.generated.ts'
if (process.argv[2] === 'generate') fs.writeFileSync(file,out)
else if (fs.readFileSync(file,'utf8') !== out) throw new Error('API drift. Run make contracts and review.')
