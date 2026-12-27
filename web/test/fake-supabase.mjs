// A stand-in for Supabase, for tests and for trying the site locally with no accounts:
// it signs sign-in tokens like Supabase Auth does (ES256, served as JWKS) and forwards
// `rpc` calls to a local Postgres that has our migrations (PGHOST/PGPORT from the caller).
import { spawn } from 'node:child_process'
import { readFileSync, writeFileSync } from 'node:fs'
import { createServer } from 'node:http'
import { exportJWK, generateKeyPair, SignJWT } from 'jose'

export function psql(args, input) {
  return new Promise((resolve) => {
    const p = spawn('psql', ['-U', 'postgres', '-d', 'postgres', '-X', '-q', '-At', '-v', 'ON_ERROR_STOP=1', ...args, '-f', '-'])
    let out = '', err = ''
    p.stdout.on('data', (d) => (out += d))
    p.stderr.on('data', (d) => (err += d))
    p.on('close', (code) => resolve({ code, out, err }))
    p.stdin.end(input)
  })
}

// Like PostgREST: JSON arrays become Postgres arrays.
const pgValue = (v) => Array.isArray(v) ? `{${v.map((x) => `"${String(x).replace(/["\\]/g, '\\$&')}"`).join(',')}}` : String(v)

async function callDb(fn, args) {
  const names = Object.keys(args)
  const params = names.map((k) => `${k} => ${args[k] === null ? 'NULL' : `:'${k}'`}`).join(', ')
  const vars = names.filter((k) => args[k] !== null).flatMap((k) => ['-v', `${k}=${pgValue(args[k])}`])
  const r = await psql(vars, `\\set VERBOSITY verbose\nset role service_role;\nselect public.${fn}(${params});\n`)
  if (r.code === 0) return { status: 200, body: r.out.trim() }
  const m = /ERROR:\s+([0-9A-Z]{5}): (.*)/.exec(r.err) ?? []
  const d = /DETAIL:\s+(.*)/.exec(r.err) ?? []
  return { status: 400, body: JSON.stringify({ code: m[1], message: m[2], details: d[1] ?? null }) }
}

/** Starts the fake on 127.0.0.1:port. Returns { issuer, token(claims, opts), close }. */
export async function startFakeSupabase({ port, secret }) {
  const { publicKey, privateKey } = await generateKeyPair('ES256')
  const jwk = { ...(await exportJWK(publicKey)), kid: 'k1', alg: 'ES256', use: 'sig' }
  const issuer = `http://127.0.0.1:${port}/auth/v1`

  const server = createServer(async (req, res) => {
    if (req.url === '/auth/v1/.well-known/jwks.json') {
      res.writeHead(200, { 'content-type': 'application/json' })
      return res.end(JSON.stringify({ keys: [jwk] }))
    }
    // A stand-in for Llama Guard: "safe", unless the wish holds one of these words.
    if (req.url === '/guard' && req.method === 'POST') {
      let raw = ''
      for await (const c of req) raw += c
      const said = JSON.parse(raw).messages.map((x) => x.content).join('\n')
      if (said.includes('zzdown')) { res.writeHead(500); return res.end() }
      res.writeHead(200, { 'content-type': 'application/json' })
      return res.end(JSON.stringify({ response: said.includes('zzunsafe') ? '\n\nunsafe\nS1' : said.includes('zzhurt') ? 'unsafe\nS11' : said.includes('zzodd') ? 'maybe?' : '\n\nsafe' }))
    }
    const m = /^\/rest\/v1\/rpc\/(api_[a-z_]+)$/.exec(req.url ?? '')
    if (m && req.method === 'POST') {
      if (req.headers.apikey !== secret || req.headers.authorization) {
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
  await new Promise((r) => server.listen(port, '127.0.0.1', r))

  const token = (claims = {}, opts = {}) => new SignJWT({
    email: 'riya@example.com', role: 'authenticated', aud: 'authenticated',
    user_metadata: { full_name: 'Riya Sharma' }, ...claims,
  }).setProtectedHeader({ alg: 'ES256', kid: 'k1' })
    .setSubject(opts.sub ?? '00000000-0000-0000-0000-00000000000a')
    .setIssuer(opts.iss ?? issuer).setIssuedAt().setExpirationTime(opts.exp ?? '1h')
    .sign(opts.key ?? privateKey)

  return { issuer, token, close: () => server.close() }
}

/** wrangler.toml without the AI binding: that one always talks to a real Cloudflare account, and tests need none. */
export function configWithoutAi(web) {
  const file = `${web}/wrangler.test.toml`
  writeFileSync(file, readFileSync(`${web}/wrangler.toml`, 'utf8').replace(/\[ai\]\nbinding = "AI"\n/, ''))
  return file
}
