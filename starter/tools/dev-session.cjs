// Local development only. Signs a one-hour token for the sample reviewer.
const { createHmac } = require('node:crypto')
const { PGRST_JWT_SECRET, SESSION, WEB_URL = 'http://localhost:5173' } = process.env
if (!PGRST_JWT_SECRET || !SESSION) throw new Error('Run make up, then make dev-session')
const encode = value => Buffer.from(JSON.stringify(value)).toString('base64url')
const claims = { ...JSON.parse(SESSION), role: 'app_member', exp: Math.floor(Date.now() / 1000) + 3600 }
const body = encode({ alg: 'HS256', typ: 'JWT' }) + '.' + encode(claims)
const signature = createHmac('sha256', PGRST_JWT_SECRET).update(body).digest('base64url')
// Browsers never send the fragment to a server.
console.log('Open ' + WEB_URL + '/#token=' + body + '.' + signature)
