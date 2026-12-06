// End-to-end API test: the real Worker (wrangler dev) talks to a fake Supabase that signs tokens like
// Supabase Auth does and forwards `rpc` calls to a real local Postgres with our migrations applied.
// Run through test/run-api.sh (it starts Postgres and sets PGHOST/PGPORT).
import { spawn } from 'node:child_process'
import { generateKeyPair, SignJWT } from 'jose'
import { psql, startFakeSupabase } from './fake-supabase.mjs'

const MOCK_PORT = 54400
const WORKER_PORT = 8799
const SECRET = 'sb_secret_test_only'
const API = `http://127.0.0.1:${WORKER_PORT}`

const fake = await startFakeSupabase({ port: MOCK_PORT, secret: SECRET })
const ISSUER = fake.issuer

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
const token = fake.token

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

  // ───────── circles ─────────
  const ORG = { sub: '00000000-0000-0000-0000-00000000000b' }
  const STRANGER = { sub: '00000000-0000-0000-0000-00000000000c' }
  await psql([], `insert into auth.users values ('${ORG.sub}', 'olivia@example.com'), ('${STRANGER.sub}', 'sam@example.com');`)
  const orgTok = await token({ email: 'olivia@example.com', user_metadata: { full_name: 'Olivia' } }, ORG)
  const riyaTok = await token()
  const samTok = await token({ email: 'sam@example.com', user_metadata: { full_name: 'Sam' } }, STRANGER)
  await get('/api/me', orgTok); await get('/api/me', samTok)

  const send = (method, path, tok, body) => fetch(API + path, {
    method, headers: { ...(tok ? { authorization: `Bearer ${tok}` } : {}), ...(body ? { 'content-type': 'application/json' } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  })
  const post = (path, tok, body = {}) => send('POST', path, tok, body)
  const expectErr = async (r, status, error) => { const b = await r.json(); eq([r.status, b.error], [status, error], 'answer') ; return b }
  const inDays = (d) => new Date(Date.now() + d * 86400e3).toISOString()
  const circle = { name: 'College Gang', gifts: 2, exchange_at: inDays(12), timezone: 'Asia/Kolkata', budget_amount: 1000, budget_currency: 'inr', reveal: 'everyone' }
  let made, code

  await check('starting a circle needs sign-in', async () => expectErr(await post('/api/circles', null, circle), 401, 'signed_out'))
  await check('dates without a time zone are refused', async () =>
    expectErr(await post('/api/circles', orgTok, { ...circle, exchange_at: '2026-12-24' }), 400, 'bad_exchange_at'))
  await check('gifts must be a whole number', async () =>
    expectErr(await post('/api/circles', orgTok, { ...circle, gifts: '2' }), 400, 'bad_gifts'))
  await check('rude circle names are refused', async () => {
    const b = await expectErr(await post('/api/circles', orgTok, { ...circle, name: 'F*ck Office' }), 400, 'please_rephrase'); eq(b.field, 'name', 'field')
  })
  await check('start a circle', async () => {
    const r = await post('/api/circles', orgTok, circle); eq(r.status, 201, 'status')
    made = await r.json(); code = made.invite_code
    eq([made.name, made.gifts, made.budget_currency, made.members, made.organizer], ['College Gang', 2, 'INR', 1, 'Olivia'], 'card')
    if (!/^[a-z]+-[a-z]+-\d{4}$/.test(code)) throw new Error('code ' + code)
  })
  await check('anyone with the link sees a preview (nothing private)', async () => {
    const r = await get(`/api/invite/${code.toUpperCase()}`); eq(r.status, 200, 'status')
    const b = await r.json(); eq([b.name, b.organizer, b.members], ['College Gang', 'Olivia', 1], 'preview')
    if ('invite_code' in b || 'people' in b) throw new Error('preview leaks')
  })
  await check('made-up invite codes → 404', async () => {
    await expectErr(await get('/api/invite/nope-nope-0000'), 404, 'invite_not_found')
    await expectErr(await get('/api/invite/%3Cscript%3E'), 404, 'invite_not_found')
  })
  const joinUrl = () => `/api/invite/${code}/join`
  await check('wishlist links only to known shops', async () =>
    expectErr(await post(joinUrl(), riyaTok, { display_name: 'Riya', wishlist: 'https://amazon.in.evil.example/x' }), 400, 'unknown_shop'))
  await check('wishes with links are pointed to the wishlist box', async () =>
    expectErr(await post(joinUrl(), riyaTok, { display_name: 'Riya', wish: 'this one: amazon.in/dp/B0X' }), 400, 'wish_has_link'))
  await check('wishes with phone numbers are refused', async () =>
    expectErr(await post(joinUrl(), riyaTok, { display_name: 'Riya', wish: 'call me 98765 43210' }), 400, 'wish_has_contact'))
  await check('rude wishes are refused', async () => {
    const b = await expectErr(await post(joinUrl(), riyaTok, { display_name: 'Riya', wish: 'sh1t gift pls' }), 400, 'please_rephrase'); eq(b.field, 'wish', 'field')
  })
  await check('more than 3 chips → 400', async () =>
    expectErr(await post(joinUrl(), riyaTok, { display_name: 'Riya', likes: ['a', 'b', 'c', 'd'] }), 400, 'too_many_chips'))
  await check('join with a wish; pasted links become handles', async () => {
    const r = await post(joinUrl(), riyaTok, {
      display_name: ' Riya ', wish: 'a really good book', likes: ['coffee', ' plants ', 'coffee'], dislikes: ['candles'],
      wishlist: 'amazon.in/hz/wishlist/ls/ABC#top', linkedin: 'https://www.linkedin.com/in/riya-s/?utm=x', x: '@riya_s', instagram: 'instagram.com/riya.s/',
    })
    eq(r.status, 200, 'status'); const b = await r.json()
    eq([b.joined, b.circle.members], [true, 2], 'joined')
    eq([b.me.display_name, b.me.wish_status, b.me.likes, b.me.wishlist_url], ['Riya', 'ok', ['coffee', 'plants'], 'https://amazon.in/hz/wishlist/ls/ABC'], 'me')
    eq([b.me.linkedin, b.me.x, b.me.instagram], ['riya-s', 'riya_s', 'riya.s'], 'socials')
  })
  await check('joining again edits your answers', async () => {
    const b = await (await post(joinUrl(), riyaTok, { display_name: 'Riya S', wish: 'a cozy blanket' })).json()
    eq([b.joined, b.me.display_name, b.me.wish, b.me.linkedin, b.circle.members], [false, 'Riya S', 'a cozy blanket', null, 2], 'edited')
  })
  await check('organizer sees who joined, never wishes', async () => {
    const b = await (await get(`/api/circles/${made.id}`, orgTok)).json()
    eq([b.organizer, b.people.length, b.people[1].name, b.people[1].has_wish], [true, 2, 'Riya S', true], 'people')
    if (JSON.stringify(b.people).includes('blanket')) throw new Error('wish leaked to organizer')
  })
  await check('members see their own answers, not the people list', async () => {
    const b = await (await get(`/api/circles/${made.id}`, riyaTok)).json()
    eq([b.organizer, b.me.wish, 'people' in b], [false, 'a cozy blanket', false], 'member view')
  })
  await check('people outside the circle get a 404', async () => {
    await expectErr(await get(`/api/circles/${made.id}`, samTok), 404, 'not_found')
    await expectErr(await get('/api/circles/not-a-uuid', samTok), 404, 'not_found')
  })
  await check('only the organizer can change things', async () => {
    await expectErr(await post(`/api/circles/${made.id}/new-invite`, riyaTok), 403, 'not_organizer')
    await expectErr(await post(`/api/circles/${made.id}/settings`, riyaTok, circle), 403, 'not_organizer')
    await expectErr(await send('DELETE', `/api/circles/${made.id}`, samTok), 403, 'not_organizer')
  })
  await check('new link: the old one stops working', async () => {
    const b = await (await post(`/api/circles/${made.id}/new-invite`, orgTok)).json()
    if (!b.invite_code || b.invite_code === code) throw new Error('no new code')
    await expectErr(await get(`/api/invite/${code}`), 404, 'invite_not_found')
    code = b.invite_code
  })
  await check('organizer changes settings before the draw', async () => {
    const r = await post(`/api/circles/${made.id}/settings`, orgTok, { ...circle, name: 'College Gang 2026', reveal: 'both_agree', budget_amount: null, budget_currency: null })
    eq(r.status, 200, 'status'); const b = await r.json(); eq([b.name, b.reveal, b.budget_amount], ['College Gang 2026', 'both_agree', null], 'settings')
  })
  await check('wrong method → 405', async () => expectErr(await send('PUT', `/api/circles/${made.id}`, orgTok), 405, 'wrong_method'))
  await check('remove needs a real member id', async () =>
    expectErr(await post(`/api/circles/${made.id}/remove`, orgTok, { member: 'x' }), 400, 'bad_member'))
  await check('a member can leave', async () => {
    eq((await (await post(`/api/circles/${made.id}/leave`, riyaTok)).json()).left, true, 'left')
    eq((await (await get('/api/me', riyaTok)).json()).circles, [], 'my circles')
  })
  await check('the organizer cannot leave (delete instead)', async () =>
    expectErr(await post(`/api/circles/${made.id}/leave`, orgTok), 400, 'organizer_cannot_leave'))
  await check('organizer deletes the circle', async () => {
    eq((await (await send('DELETE', `/api/circles/${made.id}`, orgTok)).json()).deleted, true, 'deleted')
    await expectErr(await get(`/api/circles/${made.id}`, orgTok), 404, 'not_found')
  })
} finally {
  worker.kill('SIGTERM')
  fake.close()
}
console.log(`\n${passed} passed${process.exitCode ? ', some FAILED' : ''}`)
if (process.exitCode) console.log(log.split('\n').slice(-30).join('\n'))
process.exit(process.exitCode ?? 0)
