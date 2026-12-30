// Run only inside disposable CI. The signing key is generated for this stack.
const { createHmac, randomUUID } = require('node:crypto')
const { execFileSync, spawn } = require('node:child_process')
const { createServer } = require('node:http')
const { once } = require('node:events')
const { setTimeout: wait } = require('node:timers/promises')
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
async function dispatch(worker) {
  const deliveries = []
  const provider = createServer(async (req,res) => {
    let body = ''
    for await (const data of req) body += data
    deliveries.push({key:req.headers['idempotency-key'],correlation:req.headers['x-correlation-id'],body,auth:req.headers.authorization})
    res.writeHead(202).end()
  })
  provider.listen(0,'127.0.0.1')
  await once(provider,'listening')
  const tmp = require('node:fs').mkdtempSync(require('node:path').join(require('node:os').tmpdir(),'delivery-'))
  let child
  try {
    const binary = require('node:path').resolve(tmp,'worker')
    execFileSync('go',['build','-o',binary,'./cmd/worker'],{cwd:'go'})
    child = spawn(binary,[],{stdio:['ignore','pipe','inherit'],env:{
      API_URL, DISPATCHER_JWT:jwt(worker), PROVIDER_TOKEN:'local-provider-only',
      PROVIDER_URL:'http://127.0.0.1:' + provider.address().port
    }})
    let logs = ''
    child.stdout.setEncoding('utf8').on('data', chunk => { logs += chunk })
    const deadline = Date.now() + 15000
    while ((await rpc('delivery_metrics',worker,{})).sent !== 2 || !logs.includes('"msg":"delivery"')) {
      assert.ok(Date.now() < deadline && child.exitCode === null,'worker did not finish')
      await wait(100)
    }
    assert.equal(deliveries.length,1)
    assert.equal(deliveries[0].correlation,deliveries[0].key)
    const lines = logs.split('\n').filter(Boolean).map(line => JSON.parse(line))
    // The alerts in Terraform read these fields.
    const { metrics } = lines.find(line => line.msg === 'queue')
    assert.equal(metrics.recently_failed,0)
    assert.equal(metrics.paused,false)
    assert.ok(metrics.oldest_seconds > 0)
    const log = lines.find(line => line.msg === 'delivery')
    assert.equal(log.delivery_id,deliveries[0].key)
    assert.equal(log.provider_status,202)
    assert.equal(log.outcome,'sent')
    assert.ok(log.provider_ms >= 0 && log.ack_ms >= 0)
    assert.doesNotMatch(logs,/local-provider-only|Bearer |"lease"|"approval_id"/)
    assert.match(deliveries[0].key,/^[0-9a-f-]{36}$/)
    assert.equal(deliveries[0].auth,'Bearer local-provider-only')
    assert.equal(JSON.parse(deliveries[0].body).event,'approved')
    console.log('Live approval delivery passed')
  } finally {
    if (child && child.exitCode === null) child.kill()
    provider.close()
    require('node:fs').rmSync(tmp,{recursive:true,force:true})
  }
}

async function test() {
  const { id, tenant, subject } = JSON.parse(process.env.APPROVAL_FIXTURE)
  const member = {role:'app_member',sub:subject,tenant}
  const args = {p_id:id,p_event:'approve',p_request_key:randomUUID()}
  const list = async claims => {
    const response = await fetch(API_URL + '/my_approvals?select=id,state,events',
      {headers:{Authorization:'Bearer ' + jwt(claims)},signal:AbortSignal.timeout(5000)})
    assert.equal(response.status,200)
    return response.json()
  }
  assert.deepEqual(await list({...member,tenant:randomUUID()}),[])
  assert.deepEqual(await list(member),[{id,state:'pending',events:['approve']}])
  await rpc('review',{...member,tenant:randomUUID()},args,403)
  assert.equal(await rpc('review',member,args),'approved')
  assert.equal(await rpc('review',member,args),'approved')
  assert.deepEqual(await list(member),[{id,state:'approved',events:[]}])
  const worker = {role:'app_dispatcher'}
  // The concurrency test already approved the other fixture.
  const before = await rpc('delivery_metrics',worker,{})
  assert.equal(before.pending,2)
  const job = await rpc('claim_delivery',worker,{})
  assert.equal(await rpc('finish_delivery',worker,{p_id:job.id,p_lease:job.lease,p_status:202}),'sent')
  assert.equal((await rpc('delivery_metrics',worker,{})).sent,1)
  await dispatch(worker)
}
test().catch(err => { console.error(err); process.exitCode = 1 })
