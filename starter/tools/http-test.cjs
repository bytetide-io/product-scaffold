// Run only inside disposable CI. The signing key is generated for this stack.
const { createHmac, randomUUID } = require('node:crypto')
const { execFileSync } = require('node:child_process')
const assert = require('node:assert/strict')
const { API_URL, PGRST_JWT_SECRET } = process.env
function jwt(claims) {
  const bytes = [{alg:'HS256',typ:'JWT'}, {...claims,exp:Math.floor(Date.now()/1000)+120}]
    .map(value => Buffer.from(JSON.stringify(value)).toString('base64url')).join('.')
  return bytes + '.' + createHmac('sha256',PGRST_JWT_SECRET).update(bytes).digest('base64url')
}
async function rpc(name, claims, body, status = 200) {
  const response = await fetch(API_URL + '/rpc/' + name, {
    method:'POST', headers:{Authorization:'Bearer ' + jwt(claims),'Content-Type':'application/json'},
    body:JSON.stringify(body), signal:AbortSignal.timeout(5000)
  })
  assert.equal(response.status,status,name)
  return response.json()
}
async function test() {
  const tenant = randomUUID()
  const id = execFileSync('docker',['compose','--env-file','.scaffold/images.env','exec','-T','db',
    'psql','-XqAt','-v','ON_ERROR_STOP=1','-U','postgres','-d','starter'],{
    input:"INSERT INTO app.assignment SELECT id,'" + tenant + "','alex' FROM app.approval WHERE public_sample RETURNING approval_id;"
  }).toString().trim()
  const member = {role:'app_member',sub:'alex',tenant}
  const args = {p_id:id,p_event:'approve',p_request_key:randomUUID()}
  await rpc('review',{...member,tenant:randomUUID()},args,403)
  assert.equal(await rpc('review',member,args),'approved')
  assert.equal(await rpc('review',member,args),'approved')
  const worker = {role:'app_dispatcher'}
  // The concurrency test already approved the other fixture.
  const before = await rpc('delivery_metrics',worker,{})
  assert.equal(before.pending,2)
  const job = await rpc('claim_delivery',worker,{})
  assert.equal(await rpc('finish_delivery',worker,{p_id:job.id,p_lease:job.lease,p_status:202}),'sent')
  assert.equal((await rpc('delivery_metrics',worker,{})).sent,1)
}
test().catch(err => { console.error(err); process.exitCode = 1 })
