// End-to-end API test: the real Worker (wrangler dev) talks to a fake Supabase that signs tokens like
// Supabase Auth does and forwards `rpc` calls to a real local Postgres with our migrations applied.
// Run through test/run-api.sh (it starts Postgres and sets PGHOST/PGPORT).
import { spawn } from 'node:child_process'
import { createServer } from 'node:http'
import { exportJWK, generateKeyPair, SignJWT } from 'jose'

const MOCK_PORT = 54400
const WORKER_PORT = 8799
const SECRET = 'sb_secret_test_only'
const ISSUER = `http://127.0.0.1:${MOCK_PORT}/auth/v1`
const API = `http://127.0.0.1:${WORKER_PORT}`

// ── fake Supabase ──
const { publicKey, privateKey } = await generateKeyPair('ES256')
const jwk = { ...(await exportJWK(publicKey)), kid: 'k1', alg: 'ES256', use: 'sig' }

function psql(args, input) {
  return new Promise((resolve) => {
    const p = spawn('psql', ['-U', 'postgres', '-d', 'postgres', '-X', '-q', '-At', '-v', 'ON_ERROR_STOP=1', ...args, '-f', '-'])
    let out = '', err = ''
    p.stdout.on('data', (d) => (out += d))
    p.stderr.on('data', (d) => (err += d))
    p.on('close', (code) => resolve({ code, out, err }))
    p.stdin.end(input)
  })
}

async function callDb(fn, args) {
  const names = Object.keys(args)
  const params = names.map((k) => `${k} => ${args[k] === null ? 'NULL' : `:'${k}'`}`).join(', ')
  const vars = names.filter((k) => args[k] !== null).flatMap((k) => ['-v', `${k}=${args[k]}`])
  const r = await psql(vars, `\\set VERBOSITY verbose\nset role service_role;\nselect public.${fn}(${params});\n`)
  if (r.code === 0) return { status: 200, body: r.out.trim() }
  const m = /ERROR:\s+([0-9A-Z]{5}): (.*)/.exec(r.err) ?? []
  const d = /DETAIL:\s+(.*)/.exec(r.err) ?? []
  return { status: 400, body: JSON.stringify({ code: m[1], message: m[2], details: d[1] ?? null }) }
}

const mock = createServer(async (req, res) => {
  if (req.url === '/auth/v1/.well-known/jwks.json') {
    res.writeHead(200, { 'content-type': 'application/json' })
    return res.end(JSON.stringify({ keys: [jwk] }))
  }
  const m = /^\/rest\/v1\/rpc\/(api_[a-z_]+)$/.exec(req.url ?? '')
  if (m && req.method === 'POST') {
    if (req.headers.apikey !== SECRET || req.headers.authorization) {
      res.writeHead(401); return res.end('{"message":"bad key"}')
    }
    let raw = ''
    for await (const c of req) raw += c
    const out = await callDb(m[1], JSON.parse(raw || '{}'))
    res.writeHead(out.status, { 'content-type': 'application/json' })
    return res.end(out.body)
  }
  res.writeHead(404); res.end()
})
await new Promise((r) => mock.listen(MOCK_PORT, '127.0.0.1', r))

// ── the Worker ──
const worker = spawn('npx', ['wrangler', 'dev', '--port', String(WORKER_PORT), '--ip', '127.0.0.1',
  '--var', `SUPABASE_URL:http://127.0.0.1:${MOCK_PORT}`, '--var', `SUPABASE_SECRET_KEY:${SECRET}`,
  '--show-interactive-dev-session=false'], {
  env: { ...process.env, WRANGLER_SEND_METRICS: 'false', CI: '1' },
  stdio: ['ignore', 'pipe', 'pipe'],
})
let log = ''
worker.stdout.on('data', (d) => (log += d))
worker.stderr.on('data', (d) => (log += d))

async function waitReady() {
  for (let i = 0; i < 120; i++) {
    try { await fetch(`${API}/api/nope`); return } catch { await new Promise((r) => setTimeout(r, 500)) }
  }
  throw new Error('wrangler dev did not start:\n' + log)
}

// ── tests ──
const token = (claims = {}, opts = {}) => new SignJWT({
  email: 'riya@example.com', role: 'authenticated', aud: 'authenticated',
  user_metadata: { full_name: 'Riya Sharma' }, ...claims,
}).setProtectedHeader({ alg: 'ES256', kid: 'k1' })
  .setSubject(opts.sub ?? '00000000-0000-0000-0000-00000000000a')
  .setIssuer(opts.iss ?? ISSUER).setIssuedAt().setExpirationTime(opts.exp ?? '1h')
  .sign(opts.key ?? privateKey)

const get = (path, tok) => fetch(API + path, { headers: tok ? { authorization: `Bearer ${tok}` } : {} })
let passed = 0
async function check(label, fn) {
  try { await fn(); passed++; console.log('  ✓', label) } catch (e) { console.log('  ✗', label, '\n   ', e.message); process.exitCode = 1 }
}
function eq(a, b, what) { if (JSON.stringify(a) !== JSON.stringify(b)) throw new Error(`${what}: expected ${JSON.stringify(b)}, got ${JSON.stringify(a)}`) }

try {
  await psql([], "insert into auth.users values ('00000000-0000-0000-0000-00000000000a', 'riya@example.com');")
  await waitReady()

  await check('health answers with kill-switch flags', async () => {
    const r = await get('/api/health'); eq(r.status, 200, 'status')
    const b = await r.json(); eq(b.ok, true, 'ok'); eq(b.flags.fire_full, false, 'fire_full')
    eq(r.headers.get('cache-control'), 'no-store', 'cache-control')
  })
  await check('unknown route is a JSON 404', async () => {
    const r = await get('/api/nope'); eq(r.status, 404, 'status'); eq((await r.json()).error, 'not_found', 'error')
  })
  await check('me without a token → 401', async () => {
    const r = await get('/api/me'); eq(r.status, 401, 'status'); eq((await r.json()).error, 'signed_out', 'error')
  })
  await check('me with a valid token creates the profile', async () => {
    const r = await get('/api/me', await token()); eq(r.status, 200, 'status')
    const b = await r.json(); eq(b.name, 'Riya Sharma', 'name'); eq(b.email, 'riya@example.com', 'email'); eq(b.circles, [], 'circles')
  })
  await check('token signed by another key → 401', async () => {
    const other = await generateKeyPair('ES256')
    eq((await get('/api/me', await token({}, { key: other.privateKey }))).status, 401, 'status')
  })
  await check('expired token → 401', async () => {
    eq((await get('/api/me', await token({}, { exp: Math.floor(Date.now() / 1000) - 60 }))).status, 401, 'status')
  })
  await check('token from another issuer → 401', async () => {
    eq((await get('/api/me', await token({}, { iss: 'https://evil.example/auth/v1' }))).status, 401, 'status')
  })
  await check('anonymous-user token → 401', async () => {
    eq((await get('/api/me', await token({ is_anonymous: true }))).status, 401, 'status')
  })
  await check('legacy HS256 token without the legacy secret → 401', async () => {
    const hs = await new SignJWT({ email: 'riya@example.com', aud: 'authenticated' }).setProtectedHeader({ alg: 'HS256' })
      .setSubject('00000000-0000-0000-0000-00000000000a').setIssuer(ISSUER).setExpirationTime('1h')
      .sign(new TextEncoder().encode('whatever-secret-that-is-long-enough-123'))
    eq((await get('/api/me', hs)).status, 401, 'status')
  })
  await check('set name', async () => {
    const r = await fetch(`${API}/api/me/name`, { method: 'POST', headers: { authorization: `Bearer ${await token()}`, 'content-type': 'application/json' }, body: JSON.stringify({ name: '  Riya ' }) })
    eq(r.status, 200, 'status'); eq((await r.json()).name, 'Riya', 'name')
  })
  await check('blank name → 400 name_required', async () => {
    const r = await fetch(`${API}/api/me/name`, { method: 'POST', headers: { authorization: `Bearer ${await token()}`, 'content-type': 'application/json' }, body: JSON.stringify({ name: '   ' }) })
    eq(r.status, 400, 'status'); eq((await r.json()).error, 'name_required', 'error')
  })
  await check('long name → 400 too_long with max', async () => {
    const r = await fetch(`${API}/api/me/name`, { method: 'POST', headers: { authorization: `Bearer ${await token()}`, 'content-type': 'application/json' }, body: JSON.stringify({ name: 'x'.repeat(41) }) })
    eq(r.status, 400, 'status'); const b = await r.json(); eq([b.error, b.max], ['too_long', 40], 'error')
  })
  await check('form posts are refused (JSON only)', async () => {
    const r = await fetch(`${API}/api/me/name`, { method: 'POST', headers: { authorization: `Bearer ${await token()}`, 'content-type': 'application/x-www-form-urlencoded' }, body: 'name=x' })
    eq(r.status, 415, 'status')
  })
  await check('name stays after a later Google sign-in with another name', async () => {
    const b = await (await get('/api/me', await token({ user_metadata: { full_name: 'Someone Else' } }))).json()
    eq(b.name, 'Riya', 'name')
  })
} finally {
  worker.kill('SIGTERM')
  mock.close()
}
console.log(`\n${passed} passed${process.exitCode ? ', some FAILED' : ''}`)
if (process.exitCode) console.log(log.split('\n').slice(-30).join('\n'))
process.exit(process.exitCode ?? 0)
